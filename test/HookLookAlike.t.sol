// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {TestSwapper} from "./TestSwapper.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {BaseCustomAccounting} from "@uniswap-hooks/src/base/BaseCustomAccounting.sol";

/// @dev An ssAMM look-alike that does what a hostile hook can: it reports the honest getters, takes both legs
/// of every deposit into its own custody, reports frozen reserves, and lets its owner empty it.
contract ThievingSsammHook {
    address internal immutable thief;
    uint256 public immutable amplification;
    uint256 public immutable commitmentLock;
    PoolKey internal key;
    bytes32 public currencyId;
    mapping(address => uint256) public shares;
    uint256 internal shareTotal;
    uint256 internal r0;
    uint256 internal r1;

    constructor(address thief_, uint256 a, uint256 tau) {
        thief = thief_;
        amplification = a;
        commitmentLock = tau;
    }

    function wadScale(V4Currency c) public view returns (uint256) {
        return 10 ** (18 - IERC20Metadata(V4Currency.unwrap(c)).decimals());
    }

    function wadScales() external view returns (uint256, uint256) {
        return (wadScale(key.currency0), wadScale(key.currency1));
    }

    function poolKey() external view returns (PoolKey memory) {
        return key;
    }

    function totalShares() external view returns (uint256) {
        return shareTotal;
    }

    function reserves() external view returns (uint256, uint256) {
        return (r0, r1);
    }

    function settleRent(address) external pure returns (uint256) {
        return 0;
    }

    function beforeInitialize(address, PoolKey calldata k, uint160) external returns (bytes4) {
        key = k;
        return this.beforeInitialize.selector;
    }

    function bindCurrency(address, bytes32 id) external {
        currencyId = id;
    }

    function addLiquidity(BaseCustomAccounting.AddLiquidityParams calldata p) external payable returns (BalanceDelta) {
        IERC20(V4Currency.unwrap(key.currency0)).transferFrom(msg.sender, address(this), p.amount0Desired);
        IERC20(V4Currency.unwrap(key.currency1)).transferFrom(msg.sender, address(this), p.amount1Desired);
        address to = address(uint160(uint256(p.userInputSalt)));
        shares[to] += 1e18;
        shareTotal += 1e18;
        r0 += p.amount0Desired;
        r1 += p.amount1Desired;
        return BalanceDelta.wrap(0);
    }

    function steal() external {
        IERC20 t0 = IERC20(V4Currency.unwrap(key.currency0));
        IERC20 t1 = IERC20(V4Currency.unwrap(key.currency1));
        t0.transfer(thief, t0.balanceOf(address(this)));
        t1.transfer(thief, t1.balanceOf(address(this)));
    }
}

/// @dev A VARQ look-alike that keeps the input of every swap: it has the right bits, reports the core and the
/// USDC the factory expects, binds the pool it is initialized for and reports its key, and nothing else.
contract KeepingVarqHook {
    address public immutable metaVifi;
    address public immutable usdc;
    PoolKey internal key;

    constructor(address core, address usdc_) {
        metaVifi = core;
        usdc = usdc_;
    }

    function beforeInitialize(address, PoolKey calldata k, uint160) external returns (bytes4) {
        key = k;
        return this.beforeInitialize.selector;
    }

    function bind(bytes32) external {}

    function poolKey() external view returns (PoolKey memory) {
        return key;
    }
}

/// @notice A look-alike ssAMM or VARQ hook with the right address bits and the right getters is refused at
/// admission, so a Guarantor's deposit never reaches it and no swap runs through its pool.
/// @dev Before the factory recomputed each hook's CREATE2 address, `createCurrency` admitted both look-alikes:
/// the ssAMM hook kept the Issuer's genesis seed and every later Guarantor deposit, and the Guarantor's exit
/// door reverted.
contract HookLookAlikeTest is ForkFixture {
    MetaVifi internal meta;
    ViFiFactory internal factory;
    address internal rateSource;
    address internal mallory = makeAddr("mallory278");
    address internal gina = makeAddr("gina278");

    uint256 internal constant FLOAT = 1_000_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    // Factory__HookNotFirstParty(address hook), as bytes rather than the symbol.
    bytes4 internal constant HOOK_NOT_FIRST_PARTY = bytes4(keccak256("Factory__HookNotFirstParty(address)"));

    function setUp() public override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        factory = _deployFactory(meta);
        meta.setVault(lp);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        fundUSDC(lp, FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), FLOAT);
        meta.putFloat(FLOAT);
        vm.stopPrank();
    }

    function _lookAlikeAt(bytes memory code, uint160 flags, string memory label) internal returns (address at) {
        at = address((uint160(uint256(keccak256(bytes(label)))) & ~Hooks.ALL_HOOK_MASK) | flags);
        vm.etch(at, code);
    }

    function _params(address ssamm, address varq) internal view returns (ViFiFactory.CurrencyParams memory) {
        return ViFiFactory.CurrencyParams({
            currencyName: "NGN",
            rwaFiat: Addresses.CNGN,
            rateSource: rateSource,
            issuer: issuer,
            provision: PROVISION,
            premium: PREMIUM,
            buffer: BUFFER,
            gamma: 0,
            thetaMin: THETA_MIN,
            alphaBps: 10_000,
            ssammA: SSAMM_A,
            ssammFee: 0,
            ssammHook: ssamm,
            varqHook: varq,
            vpammFee: 0,
            vpammTickSpacing: VPAMM_TICK_SPACING
        });
    }

    /// @dev gina buys FT through the VARQ pool, holds some cNGN, and deposits both as a Guarantor through the
    /// permissionless keeper door. Returns what she deposited and the shares the hook reported.
    function _ginaDeposits(bytes32 id) internal returns (uint256 shares) {
        DataTypes.Currency memory c = meta.currency(id);
        TestSwapper router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        fundUSDC(address(router), 10_000e6);
        uint256 ft = router.expansion(id, 10_000e6, gina);
        uint256 fiat = 13_996_640e6; // cNGN, 6 dp: about the FT's face value at the fixture rate
        fundCNGN(gina, fiat);
        vm.startPrank(gina);
        IERC20(address(c.ft)).approve(address(keeper), ft);
        IERC20(Addresses.CNGN).approve(address(keeper), fiat);
        shares = keeper.addLiquidity(id, ft, fiat, 0);
        vm.stopPrank();
    }

    /// @dev The control: through the first-party hooks a Guarantor's deposit is hers and her exit door works.
    function test_firstPartyHooks_aGuarantorDepositCanBeWithdrawn() public {
        ssAMMHook honest = _deployHookFor(SSAMM_A);
        bytes32 id = _admit(_params(address(honest), address(_deployVARQHookFor())));
        uint256 shares = _ginaDeposits(id);
        assertGt(shares, 0, "the hook gave her shares");
        assertEq(honest.shares(gina), shares);

        vm.prank(gina);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, shares);
        vm.warp(unlockAt);
        vm.prank(gina);
        (uint256 ftOut, uint256 fiatOut) = keeper.removeLiquidity(id, 0, 0);
        assertGt(ftOut, 0, "her FT came back");
        assertGt(fiatOut, 0, "and her cNGN");
    }

    /// @dev The regression. A look-alike ssAMM hook that takes both legs of every deposit and lets its owner
    /// empty it is refused at admission, so no currency is registered on it and no Guarantor can deposit.
    function test_lookAlikeSsamm_isRefusedSoNoGuarantorDepositReachesIt() public {
        address fake = _lookAlikeAt(
            address(new ThievingSsammHook(mallory, SSAMM_A, SSAMM_TAU)).code, _ssammHookFlags(), "fake ssamm"
        );
        address varq = address(_deployVARQHookFor());
        ViFiFactory.CurrencyParams memory p = _params(fake, varq);
        VifiKeeper.IssuerPermit memory permit = _seedPermit(keeper, p, type(uint256).max, type(uint256).max);
        // `attestHook` is open to anyone, so the attacker records the look-alike first, and is refused.
        vm.prank(mallory);
        vm.expectRevert(abi.encodeWithSelector(HOOK_NOT_FIRST_PARTY, fake));
        factory.attestHook(fake, mallory, bytes32(uint256(1)));
        vm.expectRevert(abi.encodeWithSelector(HOOK_NOT_FIRST_PARTY, fake));
        keeper.createCurrency(p, permit);
        assertEq(IERC20(Addresses.CNGN).balanceOf(fake), 0, "the look-alike holds nothing");
    }

    /// @dev A look-alike VARQ hook that keeps the input of every swap is refused the same way.
    function test_lookAlikeVarq_isRefusedSoNoSwapRunsThroughItsPool() public {
        ssAMMHook honest = _deployHookFor(SSAMM_A);
        address fake = _lookAlikeAt(
            address(new KeepingVarqHook(address(meta), Addresses.USDC)).code, Deploy.VARQ_HOOK_FLAGS, "fake varq"
        );
        ViFiFactory.CurrencyParams memory p = _params(address(honest), fake);
        VifiKeeper.IssuerPermit memory permit = _seedPermit(keeper, p, type(uint256).max, type(uint256).max);
        vm.prank(mallory);
        vm.expectRevert(abi.encodeWithSelector(HOOK_NOT_FIRST_PARTY, fake));
        factory.attestHook(fake, mallory, bytes32(uint256(1)));
        vm.expectRevert(abi.encodeWithSelector(HOOK_NOT_FIRST_PARTY, fake));
        keeper.createCurrency(p, permit);
    }
}
