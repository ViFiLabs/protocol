// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "test/ForkFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";

/// @notice Swaps rwaFiat for vFiat on a currency's ssAMM alone, as any v4 router can, with no call to the core
contract SsammOnlySwapper is IUnlockCallback {
    using SafeERC20 for IERC20;
    using TransientStateLibrary for IPoolManager;

    IPoolManager internal immutable poolManager;
    MetaVifi internal immutable core;

    constructor(address _poolManager, address _core) {
        poolManager = IPoolManager(_poolManager);
        core = MetaVifi(_core);
    }

    function fiatToVfiat(bytes32 id, uint256 fiatIn, address to) external returns (uint256) {
        IERC20(core.currency(id).rwaFiat).safeTransferFrom(msg.sender, address(this), fiatIn);
        return abi.decode(poolManager.unlock(abi.encode(id, fiatIn, to)), (uint256));
    }

    function unlockCallback(bytes calldata payload) external returns (bytes memory) {
        require(msg.sender == address(poolManager), "SsammOnlySwapper: not the PoolManager");
        (bytes32 id, uint256 fiatIn, address to) = abi.decode(payload, (bytes32, uint256, address));
        DataTypes.Currency memory c = core.currency(id);
        address vfiat = address(c.ft);
        poolManager.sync(V4Currency.wrap(c.rwaFiat));
        IERC20(c.rwaFiat).safeTransfer(address(poolManager), fiatIn);
        poolManager.settle();
        bool zeroForOne = c.rwaFiat < vfiat;
        poolManager.swap(
            c.ssammKey,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -int256(fiatIn),
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );
        int256 owed = poolManager.currencyDelta(address(this), V4Currency.wrap(vfiat));
        uint256 out = owed > 0 ? uint256(owed) : 0;
        if (out > 0) poolManager.take(V4Currency.wrap(vfiat), to, out);
        return abi.encode(out);
    }
}

/// @notice Base fork record of the stale exit price (Cyfrin #1): the ssAMM swaps at par and reads no rate, an exit
/// pays `P_R + rho`, so a street rate past that mark lets a holder of rwaFiat take the Guarantors' vFiat.
/// @dev The loss is an accepted, bounded exposure. The Guardian pause is the brake: it stops the ssAMM swap and the
/// exit while it lasts, and the drain can run again once it ends. The suite pins the bound (the Guarantors lose
/// at most the ssAMM vFiat value times the street gap, with no refill), the exit against the claim after a drain, and
/// what a pause does and does not stop. Gamma is 20 bps, the value the shipped configs carry.
contract StaleExitTest is ForkFixture {
    MetaVifi internal meta;
    ViFiFactory internal factory;
    TestSwapper internal router;
    SsammOnlySwapper internal ssammOnly;
    ssAMMHook internal hook;
    IERC20 internal vfiatToken;
    address internal trader = makeAddr("trader");

    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant GENESIS_HUB = 50_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant GAMMA_20_BPS = 2e15;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    uint256 internal constant BPS = 10_000;
    uint256 internal constant WAD = 1e18;

    /// @dev The street gap at which the route stops paying at a 1,000 USDC spend is about 30 bps, so the fuzz starts
    /// just above it. Its upper end is a 30% move.
    uint256 internal constant MIN_GAP_BPS = 31;
    uint256 internal constant MAX_GAP_BPS = 3_000;
    uint256 internal constant MIN_SPEND = 50e6;
    uint256 internal constant MAX_SPEND = 6_000e6;
    uint256 internal constant MAX_PASSES = 12;

    /// @dev A full drain spends this much per pass until a pass stops paying.
    uint256 internal constant DRAIN_CHUNK = 1_000e6;
    uint256 internal constant MAX_DRAIN_PASSES = 40;

    uint256 internal constant EXAMPLE_GAP_BPS = 500;
    uint256 internal constant EXAMPLE_SPEND = 5_000e6;

    /// @dev The exact bytes of the ssAMM hook's pause refusals.
    bytes4 internal constant SSAMM_PROTOCOL_PAUSED = bytes4(keccak256("ssAMM__ProtocolPaused(uint256)"));
    bytes4 internal constant SSAMM_CURRENCY_PAUSED = bytes4(keccak256("ssAMM__CurrencyPaused(bytes32,uint256)"));

    /// @dev The figures the audit readiness entry quotes, measured on the pinned fork, USDC 6 decimals unless noted.
    uint256 internal constant DEPTH_USDC = 10_000e6;
    uint256 internal constant ONE_PASS_OUT = 5_208_696_210;
    uint256 internal constant ONE_PASS_FEE = 10_438_269;
    uint256 internal constant ONE_PASS_LOSS = 219_134_479;
    uint256 internal constant CLAIM_OUT = 5_248_100_257;
    /// @dev The fiat a 5,000 USDC expansion routed on to rwaFiat buys at the genesis oracle (6 decimals), and how far
    /// below the exit mark that price sits.
    uint256 internal constant MINT_FIAT_OUT = 6_951_852_806_418;
    uint256 internal constant MINT_BELOW_MARK_BPS = 66;

    bytes32 internal id;

    function setUp() public override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        ssammOnly = new SsammOnlySwapper(Addresses.POOL_MANAGER, address(meta));
        meta.setVault(lp);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), GENESIS_FLOAT);
        meta.putFloat(GENESIS_FLOAT);
        vm.stopPrank();
        hook = _deployHookFor(SSAMM_A);
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: _gateFor("NGN"),
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA_20_BPS,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
        meta.pushToHub(id, GENESIS_HUB);
        vfiatToken = IERC20(address(meta.currency(id).ft));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The exit mark `P_R + rho`, fiat per USD, WAD.
    function _mark() internal view returns (uint256) {
        return _pR(meta, id) + _rho(meta, id);
    }

    /// @dev The ssAMM's vFiat reserve, 18 decimals.
    function _ssammVfiat() internal view returns (uint256) {
        (uint256 r0, uint256 r1) = hook.reserves();
        return address(meta.currency(id).ft) < meta.currency(id).rwaFiat ? r0 : r1;
    }

    /// @dev The ssAMM's vFiat valued at the exit mark, USDC 6 decimals.
    function _depthUsdc() internal view returns (uint256) {
        return _ssammVfiat() * WAD / _mark() / USDC_TO_WAD;
    }

    /// @dev A street rate `gapBps` past `mark`, fiat per USD, WAD.
    function _street(uint256 mark, uint256 gapBps) internal pure returns (uint256) {
        return mark * (BPS + gapBps) / BPS;
    }

    /// @dev The bound the suite pins: the Guarantors lose at most the ssAMM vFiat value times the street gap.
    function _lossBound(uint256 depthUsdc, uint256 gapBps) internal pure returns (uint256) {
        return depthUsdc * gapBps / BPS;
    }

    /// @dev The fees the exit books to the vault and to the Guarantors, USDC 6 decimals.
    function _fees() internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        return c.qU + c.bU;
    }

    /// @dev The Guarantors' loss on one pass at the street rate: what the exit paid, plus the fee it kept for the
    /// protocol side, less what the rwaFiat cost.
    function _loss(uint256 out, uint256 fee, uint256 spend) internal pure returns (int256) {
        return int256(out) + int256(fee) - int256(spend);
    }

    /// @dev One pass: buys rwaFiat for `spend` USDC at `street`, swaps it on the ssAMM and exits the vFiat, all in one
    /// lock. A pass the pool cannot price spends nothing and returns zero.
    function _pass(uint256 street, uint256 spend) internal returns (uint256 out, uint256 fee) {
        uint256 rwaIn = spend * street / WAD;
        deal(Addresses.CNGN, trader, rwaIn);
        uint256 feesBefore = _fees();
        vm.startPrank(trader);
        IERC20(Addresses.CNGN).approve(address(router), rwaIn);
        try router.fiatToUsdc(id, rwaIn, 0, trader) returns (uint256 usdcOut) {
            out = usdcOut;
        } catch {}
        vm.stopPrank();
        if (out != 0) fee = _fees() - feesBefore;
    }

    /// @dev Passes of `chunk` USDC at a street fixed `gapBps` past the starting mark, until a pass stops paying the
    /// trader. The stopping pass is undone. Returns the passes run and the Guarantors' total loss.
    function _drain(uint256 gapBps, uint256 chunk) internal returns (uint256 passes, int256 loss) {
        uint256 street = _street(_mark(), gapBps);
        for (uint256 i = 0; i < MAX_DRAIN_PASSES; i++) {
            uint256 snap = vm.snapshotState();
            (uint256 out, uint256 fee) = _pass(street, chunk);
            if (out <= chunk) {
                vm.revertToState(snap);
                break;
            }
            passes++;
            loss += _loss(out, fee, chunk);
        }
    }

    /// @dev Buys rwaFiat for `spend` USDC at a street `gapBps` past the mark and swaps it for vFiat on the ssAMM alone,
    /// so the trader holds the vFiat and the core is not called.
    function _swapToVfiat(uint256 spend, uint256 gapBps) internal returns (uint256 vfiatOut) {
        uint256 rwaIn = _fundTraderForSwap(spend, gapBps);
        vm.prank(trader);
        vfiatOut = ssammOnly.fiatToVfiat(id, rwaIn, trader);
    }

    /// @dev Gives the trader the rwaFiat that `spend` USDC buys at a street `gapBps` past the mark, and approves the
    /// ssAMM-only router for it.
    function _fundTraderForSwap(uint256 spend, uint256 gapBps) internal returns (uint256 rwaIn) {
        rwaIn = spend * _street(_mark(), gapBps) / WAD;
        deal(Addresses.CNGN, trader, rwaIn);
        vm.prank(trader);
        IERC20(Addresses.CNGN).approve(address(ssammOnly), rwaIn);
    }

    /// @dev A core refusal as the ssAMM swap surfaces it: v4 re-throws the hook's revert inside `WrappedError`.
    function _viaSsamm(bytes memory inner) internal view returns (bytes memory) {
        return abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            address(meta.currency(id).ssammKey.hooks),
            IHooks.beforeSwap.selector,
            inner,
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );
    }

    /// @dev Moves the trader's vFiat to the router and exits it through the core, returning the USDC paid.
    function _exit(uint256 vfiatIn) internal returns (uint256 usdcOut) {
        vm.prank(trader);
        vfiatToken.transfer(address(router), vfiatIn);
        uint256 before = IERC20(Addresses.USDC).balanceOf(trader);
        router.contraction(id, vfiatIn, trader);
        usdcOut = IERC20(Addresses.USDC).balanceOf(trader) - before;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The bound on the loss                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev At a street rate fixed past the exit mark, any run of passes through the genesis ssAMM depth costs the
    /// Guarantors at most the ssAMM vFiat value times the gap. No refill: the depth is the genesis depth throughout.
    function test_fuzz_guarantorLoss_isAtMostTheSsammDepthTimesTheStreetGap(
        uint256 gapBps,
        uint256 spend,
        uint256 passes
    ) public {
        gapBps = bound(gapBps, MIN_GAP_BPS, MAX_GAP_BPS);
        spend = bound(spend, MIN_SPEND, MAX_SPEND);
        passes = bound(passes, 1, MAX_PASSES);
        uint256 depthUsdc = _depthUsdc();
        uint256 street = _street(_mark(), gapBps);

        int256 loss;
        for (uint256 i = 0; i < passes; i++) {
            (uint256 out, uint256 fee) = _pass(street, spend);
            if (out != 0) loss += _loss(out, fee, spend);
        }

        assertLe(loss, int256(_lossBound(depthUsdc, gapBps)), "the Guarantors lost more than depth x gap");
    }

    /// @dev The bound is not slack: a full drain costs more than a third of it at every gap below. The figures are
    /// the ones `AUDIT_READINESS.md` quotes. A bound cut to a third fails here and in the fuzz. Only `rho` moves in
    /// a drain, so the exit mark rises by the vpAMM's price impact and `P_R` stays put.
    function test_guarantorLoss_aFullDrainCostsMoreThanAThirdOfTheBound() public {
        uint256[4] memory gaps = [uint256(200), 500, 1_000, 2_000];
        uint256[4] memory passesRun = [uint256(7), 8, 8, 8];
        uint256[4] memory losses = [uint256(79_217_481), 309_279_213, 695_962_546, 1_443_782_576];
        uint256[4] memory risesBps = [uint256(170), 208, 221, 247];
        uint256 depthUsdc = _depthUsdc();
        for (uint256 g = 0; g < gaps.length; g++) {
            uint256 snap = vm.snapshotState();
            uint256 markStart = _mark();
            uint256 pRStart = _pR(meta, id);
            (uint256 passes, int256 loss) = _drain(gaps[g], DRAIN_CHUNK);
            uint256 bound = _lossBound(depthUsdc, gaps[g]);
            assertEq(_pR(meta, id), pRStart, "P_R did not move");
            assertEq((_mark() - markStart) * BPS / markStart, risesBps[g], "the exit mark rose by rho alone");
            assertEq(passes, passesRun[g], "passes until the route stops paying");
            assertEq(loss, int256(losses[g]), "the Guarantors' loss over the drain");
            assertLe(loss, int256(bound), "the loss is within the bound");
            assertGt(loss, int256(bound / 3), "and is more than a third of it");
            vm.revertToState(snap);
        }
    }

    /// @dev One 5,000 USDC pass at a 5% gap, the figures in `AUDIT_READINESS.md`: the ssAMM vFiat is worth 10,000 USDC
    /// at the exit mark, the exit pays 5,208.70 USDC, and its fee is under 5% of the Guarantors' loss. So even a fee
    /// that went wholly to the Guarantors would offset less than 5% of a pass.
    function test_guarantorLoss_onePassAtAFivePercentGap() public {
        uint256 depthUsdc = _depthUsdc();
        (uint256 out, uint256 fee) = _pass(_street(_mark(), EXAMPLE_GAP_BPS), EXAMPLE_SPEND);
        int256 loss = _loss(out, fee, EXAMPLE_SPEND);
        // The ssAMM vFiat is exactly 10,000 USDC at the exit mark's exact value, so the floor sits on the edge. The
        // vpAMM opens at the premium and rho reads back one wei above it when the FT sorts first there and one wei
        // below it otherwise, so the floor lands one raw unit low in the first order. The FT's order follows the
        // factory's deployment nonce.
        assertEq(
            depthUsdc,
            meta.currency(id).ftIsCurrency0 ? DEPTH_USDC - 1 : DEPTH_USDC,
            "the ssAMM vFiat is a tenth of the provision at the exit mark"
        );
        assertEq(out, ONE_PASS_OUT, "USDC out of the exit, with no oracle print");
        assertEq(fee, ONE_PASS_FEE, "the exit fee, the vault's and the Guarantors' shares together");
        assertEq(loss, int256(ONE_PASS_LOSS), "the Guarantors' loss: profit plus fee");
        assertLe(loss, int256(_lossBound(depthUsdc, EXAMPLE_GAP_BPS)), "within the bound");
        assertLt(fee * 100, uint256(loss) * 5, "the fee is under 5% of the loss");
    }

    /// @dev At `gamma` 20 bps the route pays once the street is about 30 bps past the exit price at a 1,000 USDC
    /// spend, and about 21 bps at 100 USDC: the fee plus the curve's slippage at that size.
    function test_route_breakEvenGapAtTwoSpendSizes() public {
        assertFalse(_pays(30, 1_000e6), "1,000 USDC does not pay at 30 bps");
        assertTrue(_pays(31, 1_000e6), "and pays at 31 bps");
        assertFalse(_pays(21, 100e6), "100 USDC does not pay at 21 bps");
        assertTrue(_pays(22, 100e6), "and pays at 22 bps");
    }

    /// @dev Whether one pass of `spend` USDC at a street `gapBps` past the exit mark returns more than it cost.
    function _pays(uint256 gapBps, uint256 spend) internal returns (bool) {
        uint256 snap = vm.snapshotState();
        (uint256 out,) = _pass(_street(_mark(), gapBps), spend);
        vm.revertToState(snap);
        return out > spend;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The mint side                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev At the genesis oracle, a 5,000 USDC expansion routed on to rwaFiat buys fiat at a price below the exit
    /// mark. The trade earns once the street is stronger than that price. No print is run here.
    function test_mintSide_aRoutedExpansionBuysFiatBelowTheExitMark() public {
        uint256 mark = _mark();
        fundUSDC(trader, EXAMPLE_SPEND);
        vm.startPrank(trader);
        IERC20(Addresses.USDC).approve(address(router), EXAMPLE_SPEND);
        uint256 fiatOut = router.usdcToFiat(id, EXAMPLE_SPEND, 0, trader);
        vm.stopPrank();

        uint256 fiatPerUsd = fiatOut * WAD / EXAMPLE_SPEND;
        assertEq(fiatOut, MINT_FIAT_OUT, "the fiat a 5,000 USDC expansion buys, 1,390.37 per USD");
        assertEq((mark - fiatPerUsd) * BPS / mark, MINT_BELOW_MARK_BPS, "which is 66 bps below the exit mark");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              Exit against the claim, after a drain         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev After a drain, the vFiat the exit pays X for pays more through `claimFiat` once the currency is
    /// terminated: the claim carries no fee and no vpAMM price impact, and prices at the `P_R + rho` locked at the
    /// close. The ssAMM leg alone moves neither `P_R` nor `rho`, so the locked rate is the pre-drain exit mark.
    function test_exit_paysLessThanTheClaimAfterADrain() public {
        uint256 snap = vm.snapshotState();
        uint256 markBefore = _mark();
        uint256 vfiat = _swapToVfiat(EXAMPLE_SPEND, EXAMPLE_GAP_BPS);
        assertEq(_mark(), markBefore, "the ssAMM leg alone does not move the exit mark");
        uint256 viaExit = _exit(vfiat);
        vm.revertToState(snap);

        vfiat = _swapToVfiat(EXAMPLE_SPEND, EXAMPLE_GAP_BPS);
        meta.cosignTermination(id);
        keeper.declareTermination(id);
        uint256 lockedD = meta.currency(id).lockedD;
        uint256 before = IERC20(Addresses.USDC).balanceOf(trader);
        vm.prank(trader);
        uint256 viaClaim = meta.claimFiat(id, vfiat);
        assertEq(IERC20(Addresses.USDC).balanceOf(trader) - before, viaClaim, "the claim paid what it returned");

        assertEq(viaExit, ONE_PASS_OUT, "the exit pays 5,208.70 USDC");
        assertEq(viaClaim, CLAIM_OUT, "the claim pays 5,248.10 USDC");
        assertEq(lockedD, markBefore, "the lock is the exit mark the drain left unchanged");
        assertEq(viaClaim, vfiat * WAD / lockedD / USDC_TO_WAD, "the claim is the vFiat over the locked rate");
        assertGt(viaClaim, viaExit, "no fee and no vpAMM price impact: the claim pays more");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                What a pause does and does not stop         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A currency pause stops the ssAMM along with expansion and contraction. The ssAMM leg moves neither `P_R` nor
    /// `rho`, so the mark stays where it was, and `pause(..., 0)` frees the exit at once.
    /// @dev Re-pinned: this test asserted that the ssAMM swap went through the pause. The ssAMM now follows the pause, so
    /// the swap is refused and takes no vFiat out of the pool. The vFiat for the exit is bought before the pause.
    function test_pause_currencyPauseStopsTheSsammAndHoldsTheMark() public {
        uint256 vfiat = _swapToVfiat(EXAMPLE_SPEND, EXAMPLE_GAP_BPS);
        uint256 pRBefore = _pR(meta, id);
        uint256 rhoBefore = _rho(meta, id);
        uint256 depthBefore = _ssammVfiat();
        meta.pause(false, id, 1 days);
        uint256 until = block.timestamp + 1 days;
        bytes memory refused = _viaVARQ(meta, id, abi.encodeWithSelector(MetaVifi.CurrencyPaused.selector, id, until));

        uint256 rwaIn = _fundTraderForSwap(EXAMPLE_SPEND, EXAMPLE_GAP_BPS);
        bytes memory swapRefused = _viaSsamm(abi.encodeWithSelector(SSAMM_CURRENCY_PAUSED, id, until));
        vm.prank(trader);
        vm.expectRevert(swapRefused);
        ssammOnly.fiatToVfiat(id, rwaIn, trader);
        assertEq(_ssammVfiat(), depthBefore, "the refused swap took no vFiat out of the pool");
        assertEq(_pR(meta, id), pRBefore, "P_R did not move");
        assertEq(_rho(meta, id), rhoBefore, "rho did not move");

        vm.prank(trader);
        vfiatToken.transfer(address(router), vfiat);
        vm.expectRevert(refused);
        router.contraction(id, vfiat, trader);
        fundUSDC(address(router), 1_000e6);
        vm.expectRevert(refused);
        router.expansion(id, 1_000e6, trader);

        meta.pause(false, id, 0);
        uint256 before = IERC20(Addresses.USDC).balanceOf(trader);
        router.contraction(id, vfiat, trader);
        assertGt(
            IERC20(Addresses.USDC).balanceOf(trader) - before, EXAMPLE_SPEND, "released at once, and the exit pays"
        );
    }

    /// @dev The global pause stops the ssAMM as well, with the global error.
    /// @dev Re-pinned: this test asserted that the ssAMM swap went through the global pause. It is now refused and the
    /// pool keeps its vFiat.
    function test_pause_globalPauseStopsTheSsamm() public {
        uint256 depthBefore = _ssammVfiat();
        meta.pause(true, bytes32(0), 1 days);
        uint256 rwaIn = _fundTraderForSwap(1_000e6, EXAMPLE_GAP_BPS);
        bytes memory swapRefused = _viaSsamm(abi.encodeWithSelector(SSAMM_PROTOCOL_PAUSED, block.timestamp + 1 days));
        vm.prank(trader);
        vm.expectRevert(swapRefused);
        ssammOnly.fiatToVfiat(id, rwaIn, trader);
        assertEq(_ssammVfiat(), depthBefore, "the pool keeps its vFiat");
    }

    /// @dev Cyfrin #1's drain cannot run during a pause: the rwaFiat-for-vFiat leg, alone or inside the exit route, is
    /// refused while the currency is paused, and the pool keeps its vFiat. The brake lasts as long as the pause: once it
    /// ends, the same pass pays the holder more than it cost.
    function test_pause_theStaleExitDrainCannotRunDuringAPause() public {
        uint256 depthBefore = _ssammVfiat();
        uint256 markBefore = _mark();
        uint256 street = _street(markBefore, EXAMPLE_GAP_BPS);
        meta.pause(false, id, 1 days);
        bytes memory refused = _viaSsamm(abi.encodeWithSelector(SSAMM_CURRENCY_PAUSED, id, block.timestamp + 1 days));

        uint256 rwaIn = _fundTraderForSwap(EXAMPLE_SPEND, EXAMPLE_GAP_BPS);
        vm.prank(trader);
        vm.expectRevert(refused);
        ssammOnly.fiatToVfiat(id, rwaIn, trader);

        vm.startPrank(trader);
        IERC20(Addresses.CNGN).approve(address(router), rwaIn);
        vm.expectRevert(refused);
        router.fiatToUsdc(id, rwaIn, 0, trader);
        vm.stopPrank();
        assertEq(_ssammVfiat(), depthBefore, "no pass took vFiat out of the pool");
        assertEq(_mark(), markBefore, "and the exit mark is where it was");

        vm.warp(block.timestamp + 1 days);
        (uint256 out,) = _pass(street, EXAMPLE_SPEND);
        assertGt(out, EXAMPLE_SPEND, "once the pause has ended the pass pays more than it cost");
    }

    /// @dev Under a global pause the user doors are refused: the sweep, a removal request, a refill and, after the
    /// close, `claimBook` and `claimFiat`. The Guardian's co-sign and the Curator's declaration still go through.
    /// `claimRent` and `enforceTermination` stay paused. Once the pause is released, a terminated currency still
    /// refuses the ssAMM and both claims pay.
    /// @dev Re-pinned (name and body). The test asserted that the Guarantor doors and the termination claims stay open
    /// under a pause. The sweep, the request, the refill, `claimBook` and `claimFiat` are now refused with the protocol
    /// error, and both claims are shown to pay once the pause is released. The terminated swap reads the pause first
    /// under the pause and the termination refusal after the release.
    function test_pause_guarantorDoorsAndTheTerminationClaimsAreRefused() public {
        uint256 vfiat = _swapToVfiat(2_000e6, EXAMPLE_GAP_BPS);
        meta.pause(true, bytes32(0), 1 days);
        uint256 until = block.timestamp + 1 days;
        bytes memory refused = abi.encodeWithSelector(MetaVifi.ProtocolPaused.selector, until);
        bytes memory ssammRefused = abi.encodeWithSelector(SSAMM_PROTOCOL_PAUSED, until);
        vm.expectRevert(refused);
        meta.claimRent(id, issuer);
        vm.expectRevert(refused);
        keeper.enforceTermination(id);

        vm.expectRevert(ssammRefused);
        keeper.sweepssAMM(id);

        uint256 shares = hook.shares(issuer);
        assertGt(shares, 0, "the Issuer holds the genesis shares");
        vm.prank(issuer);
        vm.expectRevert(ssammRefused);
        keeper.requestRemoveLiquidity(id, shares / 10);

        uint256 refillFiat = 1_000e6;
        deal(Addresses.CNGN, trader, refillFiat);
        vm.startPrank(trader);
        vfiatToken.approve(address(keeper), vfiat / 4);
        IERC20(Addresses.CNGN).approve(address(keeper), refillFiat);
        vm.expectRevert(ssammRefused);
        keeper.addLiquidity(id, vfiat / 4, refillFiat, 0);
        vm.stopPrank();

        // Sized off the mark before the close.
        uint256 rwaIn = _fundTraderForSwap(100e6, EXAMPLE_GAP_BPS);
        meta.cosignTermination(id);
        keeper.declareTermination(id);
        assertTrue(meta.currency(id).terminated, "the currency closed inside the pause");

        bytes memory swapRefused = _viaSsamm(ssammRefused);
        vm.prank(trader);
        vm.expectRevert(swapRefused);
        ssammOnly.fiatToVfiat(id, rwaIn, trader);

        vm.prank(issuer);
        vm.expectRevert(ssammRefused);
        keeper.claimBook(id);
        vm.prank(trader);
        vm.expectRevert(refused);
        meta.claimFiat(id, vfiat / 2);

        // Released, the pool's own refusal of a terminated currency is what the swap reads, and the claims pay.
        meta.pause(true, bytes32(0), 0);
        uint256 before = IERC20(Addresses.USDC).balanceOf(trader);
        vm.prank(trader);
        meta.claimFiat(id, vfiat / 2);
        assertGt(IERC20(Addresses.USDC).balanceOf(trader) - before, 0, "released, claimFiat pays");

        bytes memory terminated = _viaSsamm(abi.encodeWithSelector(MetaVifi.CurrencyTerminated.selector, id));
        vm.prank(trader);
        vm.expectRevert(terminated);
        ssammOnly.fiatToVfiat(id, rwaIn, trader);

        vm.prank(issuer);
        (uint256 ftOut, uint256 fiatOut) = keeper.claimBook(id);
        assertGt(ftOut + fiatOut, 0, "released, claimBook pays the Guarantor's book");
    }
}
