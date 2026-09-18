// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";

/// @notice A stranger with no protocol relationship, swapping the vpAMM through the raw
/// `PoolManager`. The vpAMM carries no hook, so this is the whole of what an attacker needs.
contract Outsider is IUnlockCallback {
    using TransientStateLibrary for IPoolManager;

    IPoolManager internal immutable poolManager;

    constructor(IPoolManager poolManager_) {
        poolManager = poolManager_;
    }

    /// @dev Sells `ftIn` of the fiat leg for the reserve leg and takes the proceeds as ERC20,
    /// which is what moves `rt.balanceOf(poolManager)` out from under `assertRLocation`.
    function sellFtForRt(PoolKey memory key, bool zeroForOne, uint256 ftIn) external {
        poolManager.unlock(abi.encode(key, zeroForOne, ftIn));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (PoolKey memory key, bool zeroForOne, uint256 ftIn) = abi.decode(data, (PoolKey, bool, uint256));
        poolManager.swap(
            key,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -int256(ftIn),
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );
        _settle(key.currency0);
        _settle(key.currency1);
        _take(key.currency0);
        _take(key.currency1);
        return "";
    }

    function _settle(V4Currency leg) internal {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed >= 0) return;
        uint256 pay = uint256(-owed);
        poolManager.sync(leg);
        IERC20(V4Currency.unwrap(leg)).transfer(address(poolManager), pay);
        poolManager.settle();
    }

    function _take(V4Currency leg) internal {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed <= 0) return;
        poolManager.take(leg, address(this), uint256(owed));
    }
}

/// @notice The R-location invariant against an outsider who trades the hookless vpAMM.
/// @dev Canon puts R in two places only -- the pool `X_R` and the parked book `Z_R` -- and
/// `CoreLib.assertRLocation` enforces that by reading `rt.balanceOf(poolManager)`. The read is
/// only sound while nothing outside the protocol can hold the reserve leg, which is the
/// property these tests pin.
contract RLocationTest is ForkFixture {
    MetaVifi internal meta;
    ViFiFactory internal factory;
    SSAMMHook internal hook;
    ViFiRouter internal router;
    Outsider internal outsider;
    address internal rateSource;

    // `Expansion.t.sol`'s genesis sizing, reused rather than re-derived.
    uint256 internal constant GENESIS_FLOAT = 100_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant EXPAND_IN = 10_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    function setUp() public override {
        super.setUp();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED));
        meta = new MetaVifi(Addresses.USDC, Addresses.POOL_MANAGER, Addresses.POSITION_MANAGER, RR_MAX);
        router = new ViFiRouter(Addresses.POOL_MANAGER, address(meta));
        outsider = new Outsider(IPoolManager(Addresses.POOL_MANAGER));
        meta.setFloatStrategy(lp);
        meta.setRouter(address(router));
        factory = new ViFiFactory(meta);
        meta.setFactory(address(factory));
    }

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    function _createNgn() internal returns (bytes32) {
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        return factory.createCurrency(
            ViFiFactory.CurrencyParams({
                name: "ViFi vNGN",
                symbol: "vNGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev The Issuer's genesis Guarantor seed, `Realization.t.sol`'s `_seed`: without the rwa
    /// leg paired in, the ssAMM has nothing to swap the fiat leg against.
    function _seed(bytes32 id) internal {
        MetaVifi.Currency memory c = meta.currency(id);
        uint256 wF = c.ft.balanceOf(issuer);
        fundCNGN(issuer, wF / 1e12);
        vm.startPrank(issuer);
        c.ft.approve(address(factory), wF);
        IERC20(Addresses.CNGN).approve(address(factory), wF / 1e12);
        factory.seedCurrencyStableLeg(id);
        vm.stopPrank();
    }

    /// @dev `false` leaves `totalSupply` alone: the outsider's fiat stands for fiat bought on
    /// the ssAMM, which is permissionless and changes no supply either.
    function _fundOutsiderWithFt(MetaVifi.Currency memory c, uint256 amount) internal {
        deal(address(c.ft), address(outsider), amount, false);
    }

    function _rLocationHolds(MetaVifi.Currency memory c) internal view returns (bool) {
        return c.rt.totalSupply() == c.rt.balanceOf(Addresses.POOL_MANAGER) + c.zR;
    }

    function test_outsiderCannotTakeTheReserveLegOutOfThePool() public {
        bytes32 id = _createNgn();
        MetaVifi.Currency memory c = meta.currency(id);
        _fundOutsiderWithFt(c, 1_000e18);

        // v4's `take` wraps the failed ERC20 transfer in its own error, so the selector under
        // test is the pool manager's rather than the token's.
        vm.expectRevert();
        outsider.sellFtForRt(c.vpammKey, c.ftIsCurrency0, 1_000e18);

        assertEq(c.rt.balanceOf(address(outsider)), 0, "no reserve leg rests outside the protocol");
    }

    function test_rLocationSurvivesAnOutsiderSwapAttempt() public {
        bytes32 id = _createNgn();
        MetaVifi.Currency memory c = meta.currency(id);
        assertTrue(_rLocationHolds(c), "the invariant holds at genesis");
        _fundOutsiderWithFt(c, 1_000e18);

        vm.expectRevert();
        outsider.sellFtForRt(c.vpammKey, c.ftIsCurrency0, 1_000e18);

        c = meta.currency(id);
        assertTrue(_rLocationHolds(c), "the invariant still holds after the attempt");
    }

    function test_expansionStillWorksAfterAnOutsiderSwapAttempt() public {
        bytes32 id = _createNgn();
        _seed(id);
        MetaVifi.Currency memory c = meta.currency(id);
        _fundOutsiderWithFt(c, 1_000e18);

        vm.expectRevert();
        outsider.sellFtForRt(c.vpammKey, c.ftIsCurrency0, 1_000e18);

        address user = makeAddr("user");
        fundUSDC(user, EXPAND_IN);
        vm.startPrank(user);
        IERC20(Addresses.USDC).approve(address(router), EXPAND_IN);
        uint256 fiatOut = router.usdcToFiat(id, EXPAND_IN, 0, user);
        vm.stopPrank();

        assertGt(fiatOut, 0, "issuance is still open to everyone");
    }
}
