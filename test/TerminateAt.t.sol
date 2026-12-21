// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {ForcedTerminationFixture} from "test/ForcedTermination.t.sol";
import {MetaVifiHarness} from "test/MetaVifiHarness.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {ITerminator} from "src/interfaces/core/ITerminator.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {IvpAMMHook} from "src/interfaces/IvpAMMHook.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice The Curator's paused close at a chosen lock rate: `VifiKeeper.terminateAt` and the core door behind it.
/// Every revert, the two ends and the middle of the band, a fuzz of the rate across the band, the conservation of
/// the close, and the expansion attack answered by a close at the rate before it.
/// @dev The fixture is `TerminationLockBound.t.sol`'s: one funded NGN currency at the pinned fork block, opened at a
/// 5% premium, with a bystander that holds fiat from an expansion. The pool is built once in setUp, so the fuzz
/// pays for the close alone.
contract TerminateAtTest is ForkFixture {
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant ZETA_HALF = 0.5e18;
    uint256 internal constant ALPHA_60PCT = 6_000;
    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant GAMMA_30_BPS = 0.003e18;
    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant VPAMM_TICK_SPACING = 60;
    // I_R at the pinned block: O_R = 1e26/75018 less the 5% premium, so rho = pR / 20 at genesis
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant MINT_IN = 10_000e6;
    uint256 internal constant HUB_PUSH = 400e6;
    uint256 internal constant BYSTANDER_USDC = 5_000e6;
    uint256 internal constant ATTACK_USDC = 200_000e6;
    uint256 internal constant COSIGN_LAPSE = 7 days;
    uint256 internal constant PAUSE_FOR = 7 days;

    MetaVifiHarness internal meta;
    ViFiFactory internal factory;
    TestSwapper internal router;
    ssAMMHook internal hook;
    bytes32 internal id;

    address internal bystander = makeAddr("bystander");
    address internal attacker = makeAddr("attacker");
    address internal guardian = makeAddr("guardian");
    address internal curator = makeAddr("curator");

    function setUp() public override {
        super.setUp();
        address rateSource = _gateFor("NGN");
        meta = _deployGovernedHarness(RR_MAX);
        meta.setVault(lp);
        ERC4626Adapter adapter = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));

        hookTau = 1 days;
        fundUSDC(lp, PROVISION + PROVISION / 50);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), PROVISION + PROVISION / 50);
        meta.putFloat(PROVISION + PROVISION / 50);
        vm.stopPrank();
        hook = _deployHookFor(SSAMM_A);
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: _rateSourceFor("NGN", rateSource),
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: ZETA_HALF,
                gamma: GAMMA_30_BPS,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_60PCT,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
        fundUSDC(address(this), MINT_IN);
        IERC20(Addresses.USDC).transfer(address(meta), MINT_IN);
        meta.exposed_mint(id, MINT_IN);
        meta.pushToHub(id, HUB_PUSH);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));

        governance.grantRole(governance.GUARDIAN_ROLE(), guardian, 0);
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);

        // A holder with fiat in hand besides the ssAMM book, so the claims have someone to pay
        fundUSDC(address(router), BYSTANDER_USDC);
        router.expansion(id, BYSTANDER_USDC, bystander);
    }

    /*  helpers  */

    function _cosign() internal {
        vm.prank(guardian);
        meta.cosignTermination(id);
    }

    function _pause() internal {
        meta.pause(false, id, PAUSE_FOR);
    }

    function _ready() internal {
        _cosign();
        _pause();
    }

    /// @dev The band restated from the pool's own reserves: the protocol rate, and the circulating fiat over what an
    /// exit of all of it buys, rounded up. Written out rather than read from the library so the two can disagree
    function _band() internal view returns (uint256 lo, uint256 hi) {
        DataTypes.Currency memory c = meta.currency(id);
        lo = Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
        (uint256 xR, uint256 yF) = CoreLib.reservesAt(c.vpammKey, c.ftIsCurrency0);
        uint256 wF = c.ft.totalSupply() - yF - c.zF;
        uint256 exitR = ExitMath.optimalR(wF, xR, yF, lo);
        hi = Math.mulDiv(wF, 1e18, exitR, Math.Rounding.Ceil);
    }

    function _wF() internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        (, uint256 yF) = CoreLib.reservesAt(c.vpammKey, c.ftIsCurrency0);
        return c.ft.totalSupply() - yF - c.zF;
    }

    /// @dev The Curator closes at lockedD, and the close is checked against what the core held before it: the
    /// escrow keeps the holders' whole claim at lockedD, and the escrow, hub and vault fee book before the close
    /// equal the escrow after it plus the vault's take, to the raw unit
    function _closeAt(uint256 lockedD) internal returns (uint256 take) {
        DataTypes.Currency memory before_ = meta.currency(id);
        uint256 wF = _wF();
        uint256 floatBefore = meta.aU();

        vm.expectEmit(true, true, false, true, address(keeper));
        emit ITerminator.TerminationRateDeclared(id, curator, lockedD);
        vm.prank(curator);
        take = keeper.terminateAt(id, lockedD);

        DataTypes.Currency memory c = meta.currency(id);
        assertTrue(c.terminated, "closed");
        assertEq(c.lockedD, lockedD, "the rate is the Curator's");
        assertEq(c.sU, Math.mulDiv(wF, 1e6, lockedD, Math.Rounding.Ceil), "the escrow is the holders' claim at lockedD");
        assertEq(before_.sU + before_.hU + before_.qU, c.sU + take, "escrow plus take equal what the close unwound");
        assertEq(c.hU + c.qU, 0, "the hub and the vault fee book are swept");
        assertEq(meta.aU(), floatBefore + take, "the take landed in the float");
    }

    /// @dev A holder's claim pays its fiat at the locked rate, rounded down. The claim waits for the pause to end,
    /// and the pause does not change the rate, so the clock moves to the pause's end first
    function _assertClaimPaysAt(address who, uint256 lockedD) internal {
        vm.warp(meta.pausedUntilOf(id));
        uint256 ft = meta.currency(id).ft.balanceOf(who);
        assertGt(ft, 0, "the holder has fiat");
        vm.prank(who);
        uint256 paid = meta.claimFiat(id, ft);
        assertEq(paid, Math.mulDiv(ft, 1e18, lockedD) / 1e12, "the claim pays fiat over lockedD");
    }

    /*  every revert  */

    function test_terminateAt_refusesWhileNothingIsPaused() public {
        _cosign();
        (uint256 lo,) = _band();
        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__NotPaused.selector, id));
        keeper.terminateAt(id, lo);
    }

    function test_terminateAt_refusesOnceThePauseHasEnded() public {
        _cosign();
        meta.pause(false, id, 1 days);
        vm.warp(vm.getBlockTimestamp() + 1 days);
        (uint256 lo,) = _band();
        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__NotPaused.selector, id));
        keeper.terminateAt(id, lo);
    }

    function test_terminateAt_opensUnderAProtocolWidePause() public {
        _cosign();
        meta.pause(true, bytes32(0), PAUSE_FOR);
        (uint256 lo,) = _band();
        vm.prank(curator);
        keeper.terminateAt(id, lo);
        assertTrue(meta.currency(id).terminated, "a protocol-wide pause is enough");
    }

    function test_terminateAt_refusesWithoutACosign() public {
        _pause();
        (uint256 lo,) = _band();
        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__NotCosigned.selector, id));
        keeper.terminateAt(id, lo);
    }

    function test_terminateAt_refusesALapsedCosign() public {
        _cosign();
        vm.warp(vm.getBlockTimestamp() + 1);
        _pause();
        // The pause outlasts the co-sign by a second, so only the co-sign is the refusal
        vm.warp(vm.getBlockTimestamp() + COSIGN_LAPSE - 1);
        assertLt(vm.getBlockTimestamp(), meta.pausedUntilOf(id), "still paused");
        (uint256 lo,) = _band();
        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CosignExpired.selector, id));
        keeper.terminateAt(id, lo);
    }

    function test_terminateAt_refusesANonCurator() public {
        _ready();
        (uint256 lo,) = _band();
        address stranger = makeAddr("stranger");
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(Errors.Keeper__NotCurator.selector, stranger));
        keeper.terminateAt(id, lo);
    }

    function test_terminateAt_isClosedToACallerOtherThanTheKeeper() public {
        _ready();
        (uint256 lo,) = _band();
        vm.prank(curator);
        vm.expectRevert(Errors.Core__NotKeeper.selector);
        meta.terminateAt(id, lo);
    }

    /// @dev An unknown id can never be co-signed, since the co-sign resolves the entry, so the door refuses it there
    function test_terminateAt_refusesAnUnknownCurrency() public {
        bytes32 ghost = keccak256("ghost");
        vm.prank(guardian);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, ghost));
        meta.cosignTermination(ghost);

        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__NotCosigned.selector, ghost));
        keeper.terminateAt(ghost, 1e18);
    }

    function test_terminateAt_refusesBelowTheProtocolRate() public {
        _ready();
        (uint256 lo, uint256 hi) = _band();
        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__LockedDOutOfBand.selector, lo - 1, lo, hi));
        keeper.terminateAt(id, lo - 1);
    }

    function test_terminateAt_refusesAZeroRate() public {
        _ready();
        (uint256 lo, uint256 hi) = _band();
        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__LockedDOutOfBand.selector, 0, lo, hi));
        keeper.terminateAt(id, 0);
    }

    function test_terminateAt_refusesAboveTheExitAverageRate() public {
        _ready();
        (uint256 lo, uint256 hi) = _band();
        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__LockedDOutOfBand.selector, hi + 1, lo, hi));
        keeper.terminateAt(id, hi + 1);
    }

    function test_terminateAt_refusesASecondTermination() public {
        _ready();
        (uint256 lo,) = _band();
        vm.prank(curator);
        keeper.terminateAt(id, lo);

        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id));
        keeper.terminateAt(id, lo);
    }

    function test_terminateAt_refusesACurrencyTheOtherDoorClosed() public {
        _ready();
        (uint256 lo,) = _band();
        vm.prank(curator);
        keeper.declareTermination(id);

        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id));
        keeper.terminateAt(id, lo);
    }

    /*  the band  */

    function test_terminateAt_bandHoldsTheSpotLock() public view {
        (uint256 lo, uint256 hi) = _band();
        uint256 spot = _dMark(meta, id);
        assertLe(lo, spot, "the spot lock is not below the protocol rate");
        assertGe(hi, spot, "the spot lock is not above the exit average");
        assertLt(lo, hi, "the band is not empty at the fixture");
    }

    function test_terminateAt_closesAtTheProtocolRate() public {
        _ready();
        (uint256 lo,) = _band();
        _closeAt(lo);
        // Every holder is paid at the lowest rate the band allows, and the escrow covers every claim
        _assertClaimPaysAt(bystander, lo);
    }

    function test_terminateAt_closesAtTheExitAverageRate() public {
        _ready();
        (, uint256 hi) = _band();
        _closeAt(hi);
        _assertClaimPaysAt(bystander, hi);
    }

    /// @dev The nav prices the circulating fiat at the gross exit value, rounded up to USDC. A close at the top owes
    /// the holders that value and no more, so the nav does not move across it beyond the USDC rounding, while a close
    /// at the bottom takes value from the vault
    function test_terminateAt_atTheTopTheNavBooksWhatTheClaimsOwe() public {
        _ready();
        DataTypes.Currency memory c = meta.currency(id);
        (uint256 xR, uint256 yF) = CoreLib.reservesAt(c.vpammKey, c.ftIsCurrency0);
        uint256 wF = c.ft.totalSupply() - yF - c.zF;
        (uint256 lo, uint256 hi) = _band();
        uint256 exitValue = Math.ceilDiv(ExitMath.optimalR(wF, xR, yF, lo), 1e12);
        uint256 snap = vm.snapshotState();

        uint256 navBefore = meta.nav();
        _closeAt(hi);
        uint256 navTop = meta.nav();
        assertLe(meta.currency(id).sU, exitValue, "the claims at the top stay within the exit value");
        assertApproxEqAbs(navTop, navBefore, 2e12, "the nav does not move across a close at the top");

        vm.revertToState(snap);
        _closeAt(lo);
        assertLt(meta.nav(), navTop, "a close at the bottom takes value from the vault");
    }

    /// @dev With no redemption tokens in the pool an exit buys nothing, and the top of the band is the live spot
    function test_terminateAt_aPoolWithNoRedemptionTokensTopsTheBandAtTheSpot() public {
        _ready();
        uint256 spot = _dMark(meta, id);
        uint256 lo = _pR(meta, id);
        DataTypes.Currency memory c = meta.currency(id);
        vm.mockCall(
            address(c.vpammKey.hooks),
            abi.encodeCall(IvpAMMHook.reserves, (PoolIdLibrary.toId(c.vpammKey))),
            abi.encode(uint256(0), uint256(0))
        );
        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__LockedDOutOfBand.selector, spot + 1, lo, spot));
        keeper.terminateAt(id, spot + 1);
    }

    function test_terminateAt_closesInTheMiddleOfTheBand() public {
        _ready();
        (uint256 lo, uint256 hi) = _band();
        uint256 mid = lo + (hi - lo) / 2;
        _closeAt(mid);
        _assertClaimPaysAt(bystander, mid);
    }

    function test_terminateAt_atTheSpotRateWritesTheOtherDoorsTerminalState() public {
        _ready();
        uint256 spot = _dMark(meta, id);
        uint256 snap = vm.snapshotState();
        vm.prank(curator);
        uint256 viaOther = keeper.declareTermination(id);
        assertEq(meta.currency(id).lockedD, spot, "the other door locks pR + rho");
        DataTypes.Currency memory other = meta.currency(id);
        uint256 otherFloat = meta.aU();

        vm.revertToState(snap);
        uint256 viaAt = _closeAt(spot);
        DataTypes.Currency memory chosen = meta.currency(id);
        assertEq(viaAt, viaOther, "the same take");
        assertEq(chosen.sU, other.sU, "the same escrow");
        assertEq(chosen.zR, other.zR, "the same parked redemption tokens");
        assertEq(chosen.zF, other.zF, "the same parked fiat");
        assertEq(meta.aU(), otherFloat, "the same float");
    }

    /// @dev The whole band: the escrow holds the holders' claim at the chosen rate and the close conserves value
    function testFuzz_terminateAt_conservesValueAcrossTheBand(uint256 lockedD) public {
        _ready();
        (uint256 lo, uint256 hi) = _band();
        lockedD = bound(lockedD, lo, hi);
        _closeAt(lockedD);
        _assertClaimPaysAt(bystander, lockedD);
    }

    /*  Cyfrin 29: an expansion before the close, answered by a close at the rate before it  */

    function test_terminateAt_answersAnExpansionAttackAtTheRateBeforeIt() public {
        uint256 rateBefore = _dMark(meta, id);
        uint256 snap = vm.snapshotState();

        // The baseline: no attack, the spot lock, the vault's take
        _cosign();
        vm.prank(curator);
        uint256 take0 = keeper.declareTermination(id);
        vm.revertToState(snap);

        // The attack: an outsider expands, which pulls rho down and with it the spot lock
        fundUSDC(address(router), ATTACK_USDC);
        router.expansion(id, ATTACK_USDC, attacker);
        uint256 attackerFt = meta.currency(id).ft.balanceOf(attacker);
        assertLt(_dMark(meta, id), rateBefore, "the expansion lowered the spot lock");
        uint256 snapAttack = vm.snapshotState();

        // The spot door pays the attacker at the lowered rate and the vault takes less than at baseline
        _cosign();
        vm.prank(curator);
        uint256 takeSpot = keeper.declareTermination(id);
        vm.prank(attacker);
        uint256 paidSpot = meta.claimFiat(id, attackerFt);
        assertLt(takeSpot, take0, "the spot lock hands the vault's take to the claims");
        vm.revertToState(snapAttack);

        // The governance door: pause, co-sign, close at the highest rate the band allows. The rate before the attack
        // is above that top, because the attacker's fiat is circulating and an exit of all of it walks down the
        // curve, so the Curator cannot restore it exactly
        _ready();
        (, uint256 hi) = _band();
        assertLt(hi, rateBefore, "the top of the band is below the rate before the attack");
        uint256 take1 = _closeAt(hi);
        vm.warp(meta.pausedUntilOf(id));
        vm.prank(attacker);
        uint256 paidAt = meta.claimFiat(id, attackerFt);

        assertLt(paidAt, ATTACK_USDC, "the attacker is paid less than it put in");
        assertLt(paidAt, paidSpot, "and less than the spot lock paid it");
        assertGe(take1, take0, "the vault is not worse off than with no attack");
        emit log_named_uint("attacker paid at the spot lock", paidSpot);
        emit log_named_uint("attacker paid at the chosen rate", paidAt);
        emit log_named_uint("attacker put in", ATTACK_USDC);
        emit log_named_uint("rate before the attack", rateBefore);
        emit log_named_uint("top of the band after it", hi);
    }

    /*  gas  */

    function test_terminateAt_gas() public {
        _ready();
        (uint256 lo,) = _band();
        vm.prank(curator);
        keeper.terminateAt(id, lo);
        vm.snapshotGasLastCall("VifiKeeper.terminateAt");
    }
}

/// @notice A close while a loss past the vault's claim stands: the exit-value equity covers it, so only the top of the
/// band keeps it covered. A lower rate pays the vault less than the equity and leaves the loss standing.
/// @dev The fixture is `ForcedTermination.t.sol`'s: a real vault, a Morpho venue and two live currencies, one of
/// them with a holder that expanded. The venue is repriced so the books exceed the backing by the loss the equity
/// covers less 1,000 USDC, and a mark leaves it pending.
contract TerminateAtPendingLossTest is ForcedTerminationFixture {
    bytes32 internal second;
    address internal guardian = makeAddr("guardian");
    address internal curator = makeAddr("curator");
    address internal holder = makeAddr("holder");

    function setUp() public override {
        super.setUp();
        fundUSDC(lp, PROVISION);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), PROVISION);
        vault.deposit(PROVISION, lp);
        vm.stopPrank();
        id = _open("NGN");
        second = _open("NGN2");
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        governance.grantRole(governance.GUARDIAN_ROLE(), guardian, 0);
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);
        fundUSDC(address(router), 20_000e6);
        router.expansion(id, 20_000e6, holder);
    }

    function _band() internal view returns (uint256 lo, uint256 hi) {
        DataTypes.Currency memory c = meta.currency(id);
        lo = Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
        (uint256 xR, uint256 yF) = CoreLib.reservesAt(c.vpammKey, c.ftIsCurrency0);
        uint256 wF = c.ft.totalSupply() - yF - c.zF;
        hi = Math.mulDiv(wF, 1e18, ExitMath.optimalR(wF, xR, yF, lo), Math.Rounding.Ceil);
    }

    function _ready() internal {
        vm.startPrank(guardian);
        meta.cosignTermination(id);
        meta.pause(false, id, 7 days);
        vm.stopPrank();
    }

    function _pendLoss() internal {
        _impair(_lossCeiling() - 1_000e6);
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "the equity covers the loss");
        assertGt(_unbooked(), 0, "a loss is pending");
    }

    function test_terminateAt_refusesARateBelowTheTopWhileALossIsPending() public {
        _pendLoss();
        _ready();
        (uint256 lo, uint256 hi) = _band();
        uint256 mid = lo + (hi - lo) / 2;

        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__LockedDBelowTopUnderLoss.selector, lo, hi));
        keeper.terminateAt(id, lo);

        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__LockedDBelowTopUnderLoss.selector, mid, hi));
        keeper.terminateAt(id, mid);

        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__LockedDBelowTopUnderLoss.selector, hi - 1, hi));
        keeper.terminateAt(id, hi - 1);
    }

    function test_terminateAt_atTheTopWhileALossIsPendingCoversItAndLeavesTheOtherCurrencyLive() public {
        _pendLoss();
        _ready();
        (, uint256 hi) = _band();
        uint256 unbooked = _unbooked();

        vm.prank(curator);
        uint256 take = keeper.terminateAt(id, hi);

        assertGt(take, unbooked, "the vault's take covers the pending loss");
        // The loss is now inside the vault's claim, so the raise has nothing to book and closes nothing
        vm.expectPartialRevert(Errors.Core__ForcedRealizationNotRequired.selector);
        keeper.realizeForLoss();
        assertFalse(meta.currency(second).terminated, "the other currency stays live");

        vm.warp(meta.pausedUntilOf(id));
        uint256 ft = meta.currency(id).ft.balanceOf(holder);
        vm.prank(holder);
        uint256 paid = meta.claimFiat(id, ft);
        assertEq(paid, Math.mulDiv(ft, 1e18, hi) / 1e12, "the holder is paid at the top of the band");
    }

    /// @dev The lens names the one rate terminateAt takes while a loss stands, and the rate it hands back is accepted
    function test_terminationBand_flagsAPendingLossAndNamesTheTop() public {
        (uint256 lo0, uint256 spot0, uint256 hi0, bool pending0) = lens.terminationBand(id);
        assertFalse(pending0, "no loss yet");
        (uint256 lo, uint256 hi) = _band();
        assertEq(lo0, lo, "the bottom");
        assertEq(hi0, hi, "the top");
        assertGe(hi0, spot0, "the spot is inside the band");

        _pendLoss();
        (,, uint256 hi1, bool pending1) = lens.terminationBand(id);
        assertTrue(pending1, "a loss past the vault's claim stands");
        _ready();
        vm.prank(curator);
        keeper.terminateAt(id, hi1);
        assertEq(meta.currency(id).lockedD, hi1, "the top the lens named closed it");
    }

    function test_terminateAt_allowsALowerRateOnceTheLossIsGone() public {
        _pendLoss();
        vm.clearMockedCalls();
        keeper.markYield();
        assertEq(meta.pendingLossSince(), 0, "the record closed with the loss");
        _ready();
        (uint256 lo,) = _band();
        vm.prank(curator);
        keeper.terminateAt(id, lo);
        assertEq(meta.currency(id).lockedD, lo, "no loss stands, so any rate in the band is open");
    }
}
