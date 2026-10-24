// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";

/// @dev An rwaFiat whose transfers run one stored call on the receiver's behalf, as a hostile
/// token would. `to == trigger` picks the transfer that fires it, and it fires once.
contract HostileFiat is ERC20 {
    address public target;
    address public trigger;
    bytes public data;
    bool public fired;

    constructor() ERC20("Hostile Fiat", "HF") {}

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function arm(address target_, bytes calldata data_, address trigger_) external {
        target = target_;
        data = data_;
        trigger = trigger_;
        fired = false;
    }

    function _update(address from, address to, uint256 value) internal override {
        super._update(from, to, value);
        if (target != address(0) && to == trigger && from != address(0)) {
            address t = target;
            target = address(0);
            fired = true;
            (bool ok,) = t.call(data);
            ok;
        }
    }
}

/// @dev Records what the core and the vault say inside the window, and tries to deposit there.
contract WindowProbe {
    MetaVifi internal immutable meta;
    VifiUSDC internal immutable vault;
    IERC20 internal immutable usdc;

    uint256 public constant DEPOSIT = 10_000e6;

    uint256 public navLMid;
    uint256 public aUMid;
    uint256 public navMid;
    bool public navReadable;
    uint256 public priceMid;
    uint256 public sharesMid;
    bool public depositOk;
    bytes public depositRevert;

    constructor(MetaVifi meta_, VifiUSDC vault_, IERC20 usdc_) {
        meta = meta_;
        vault = vault_;
        usdc = usdc_;
    }

    function snap() external {
        navLMid = meta.navL();
        aUMid = meta.aU();
        try meta.nav() returns (uint256 n) {
            navMid = n;
            navReadable = true;
        } catch {}
        priceMid = vault.sharePrice();
        usdc.approve(address(vault), type(uint256).max);
        try vault.deposit(DEPOSIT, address(this)) returns (uint256 s) {
            sharesMid = s;
            depositOk = true;
        } catch (bytes memory r) {
            depositRevert = r;
        }
    }
}

/// @dev Sells rwaFiat into a currency's ssAMM book, either inside a lock that is already open (as a
/// hostile token does mid-door) or in a lock of its own (the control).
contract SsammSeller is IUnlockCallback {
    using SafeERC20 for IERC20;

    IPoolManager internal immutable poolManager;
    MetaVifi internal immutable meta;

    uint256 public out;
    bool public ok;
    bytes public err;

    constructor(IPoolManager poolManager_, MetaVifi meta_) {
        poolManager = poolManager_;
        meta = meta_;
    }

    function inOpenLock(bytes32 id, uint256 amountIn) external {
        try this.sell(id, amountIn) returns (uint256 o) {
            out = o;
            ok = true;
        } catch (bytes memory r) {
            err = r;
        }
    }

    function inOwnLock(bytes32 id, uint256 amountIn) external {
        out = abi.decode(poolManager.unlock(abi.encode(id, amountIn)), (uint256));
        ok = true;
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (bytes32 id, uint256 amountIn) = abi.decode(data, (bytes32, uint256));
        return abi.encode(sell(id, amountIn));
    }

    function sell(bytes32 id, uint256 amountIn) public returns (uint256 got) {
        MetaVifi.Currency memory c = meta.currency(id);
        bool zeroForOne = V4Currency.unwrap(c.ssammKey.currency0) == c.rwaFiat;
        poolManager.sync(V4Currency.wrap(c.rwaFiat));
        IERC20(c.rwaFiat).safeTransfer(address(poolManager), amountIn);
        poolManager.settle();
        BalanceDelta d = poolManager.swap(
            c.ssammKey,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -int256(amountIn),
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );
        int128 g = zeroForOne ? d.amount1() : d.amount0();
        // forge-lint: disable-next-line(unsafe-typecast) , an exact-in swap's output leg is positive
        got = uint256(uint128(g));
        poolManager.take(V4Currency.wrap(address(c.ft)), address(this), got);
    }
}

/// @notice A hostile rwaFiat runs code while the Issuer's Permit2 pull moves it, between
/// `registerCurrency` and `addLiquidity`, where the core guard is free.
contract ReentrantRwaFiatTest is ForkFixture {
    MetaVifi internal core;
    ViFiFactory internal factory;
    VifiUSDC internal vault;
    HostileFiat internal fiat;
    WindowProbe internal probe;

    uint256 internal constant FLOAT = 1_000_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant SSAMM_A = 1_000;

    function setUp() public override {
        super.setUp();
        core = _deployGovernedCore(RR_MAX);
        vault = new VifiUSDC(address(core), Addresses.USDC, core.governance(), 1 days, 2 days);
        core.setVault(address(vault));
        factory = _deployFactory(core);
        core.setFactory(address(factory));
        _deployKeeper(core, factory);

        fundUSDC(lp, FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), FLOAT);
        vault.deposit(FLOAT, lp);
        vm.stopPrank();

        fiat = new HostileFiat();
        probe = new WindowProbe(core, vault, IERC20(Addresses.USDC));
        fundUSDC(address(probe), probe.DEPOSIT());
    }

    function _params() internal returns (ViFiFactory.CurrencyParams memory) {
        return ViFiFactory.CurrencyParams({
            currencyName: "NGN",
            rwaFiat: address(fiat),
            rateSource: _gateFor("NGN"),
            issuer: issuer,
            provision: PROVISION,
            premium: PREMIUM,
            buffer: BUFFER,
            gamma: GAMMA,
            thetaMin: THETA_MIN,
            alphaBps: ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: 0,
            ssammHook: address(_deployHookFor(SSAMM_A)),
            varqHook: address(_deployVARQHookFor()),
            vpammFee: 0,
            vpammTickSpacing: 60
        });
    }

    /// @dev What the vault charges inside the window against what it charges once genesis is done.
    function test_permit2Window_vaultPriceMatchesTheFinalPrice() public {
        ViFiFactory.CurrencyParams memory p = _params();
        fiat.mint(issuer, 1e30);
        _approvePermit2(issuer, address(fiat));
        _approvePermit2(issuer, Addresses.USDC);
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, type(uint256).max, type(uint256).max);

        fiat.arm(address(probe), abi.encodeCall(WindowProbe.snap, ()), address(core));
        keeper.createCurrency(p, permit);
        assertTrue(fiat.fired(), "the hostile token ran inside the pull");

        uint256 navLAfter = core.navL();
        uint256 priceAfter = vault.sharePrice();
        assertEq(probe.navLMid(), navLAfter, "navL inside the pull is the final navL");
        assertEq(probe.priceMid(), priceAfter, "so is the share price");
        assertFalse(probe.depositOk(), "a vault deposit cannot run inside the keeper's lock");
        assertEq(
            probe.depositRevert(),
            abi.encodeWithSelector(IPoolManager.AlreadyUnlocked.selector),
            "it reverts on the nested unlock"
        );
    }

    /// @dev A hostile token sells rwaFiat into the ssAMM from inside a Guarantor's payout, after the
    /// shares burn and the reserves fall and before the second leg is paid. The same sale after the
    /// door is the control. Output, reserves, theta and the payout must match.
    function test_ssammSwapInsideAPayout_matchesTheSwapAfterIt() public {
        ViFiFactory.CurrencyParams memory p = _params();
        fiat.mint(issuer, 1e30);
        _approvePermit2(issuer, address(fiat));
        _approvePermit2(issuer, Addresses.USDC);
        bytes32 id = keccak256(bytes(p.currencyName));
        keeper.createCurrency(p, _seedPermit(p, type(uint256).max, type(uint256).max));

        MetaVifi.Currency memory c = core.currency(id);
        ssAMMHook hook = ssAMMHook(address(c.ssammKey.hooks));
        address guarantor = makeAddr("guarantor");
        deal(address(c.ft), guarantor, 1_000e18);
        fiat.mint(guarantor, 1_000e6);
        vm.startPrank(guarantor);
        IERC20(address(c.ft)).approve(address(keeper), type(uint256).max);
        fiat.approve(address(keeper), type(uint256).max);
        uint256 shares = keeper.addLiquidity(id, 100e18, 100e6, 0);
        keeper.requestRemoveLiquidity(id, shares);
        vm.stopPrank();
        vm.warp(block.timestamp + SSAMM_TAU + 1);

        SsammSeller seller = new SsammSeller(IPoolManager(Addresses.POOL_MANAGER), core);
        fiat.mint(address(seller), 50e6);
        uint256 snap = vm.snapshotState();

        fiat.arm(address(seller), abi.encodeCall(SsammSeller.inOpenLock, (id, 5e6)), guarantor);
        vm.prank(guarantor);
        (uint256 ftA, uint256 fiatA) = keeper.removeLiquidity(id, 0, 0);
        assertTrue(fiat.fired(), "the token ran inside the payout");
        (uint256 r0A, uint256 r1A) = hook.reserves();
        uint256 thetaA = core.theta(id);
        uint256 outA = seller.out();
        bool okA = seller.ok();
        bytes memory errA = seller.err();

        vm.revertToState(snap);

        vm.prank(guarantor);
        (uint256 ftB, uint256 fiatB) = keeper.removeLiquidity(id, 0, 0);
        seller.inOwnLock(id, 5e6);
        (uint256 r0B, uint256 r1B) = hook.reserves();

        assertTrue(okA, "the swap ran inside the payout");
        assertEq(errA, "", "and did not revert");
        assertEq(outA, seller.out(), "same swap output as the control");
        assertEq(ftA, ftB, "same FT payout");
        assertEq(fiatA, fiatB, "same rwaFiat payout");
        assertEq(r0A, r0B, "same reserve 0");
        assertEq(r1A, r1B, "same reserve 1");
        assertEq(thetaA, core.theta(id), "same theta");
    }
}
