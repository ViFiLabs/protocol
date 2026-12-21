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
import {PULL_ROUNDINGS_PER_CURRENCY} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {ITerminator} from "src/interfaces/core/ITerminator.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {AYC_VALUE_READS} from "src/lib/AycLib.sol";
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

/// @notice The state the refusals of terminateAt are tested in: `ForcedTermination.t.sol`'s real vault, Morpho venue
/// and two live currencies, one of them with a holder that expanded. The venue is repriced so the books exceed the
/// backing by the loss the equity covers less 1,000 USDC.
abstract contract TerminateAtRefusalFixture is ForcedTerminationFixture {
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

    /// @dev The loss past the vault's claim as the door counts it: the claim leaves out the float reserved for a
    /// struck epoch
    function _doorPast() internal view returns (uint256) {
        uint256 booked = meta.aU() + meta.tU();
        uint256 claim = meta.aU() - meta.aResU();
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            booked += c.sU + c.hU + c.qU + c.bU;
            if (c.terminated) continue;
            claim += c.hU + c.qU + (c.sU - c.rt.totalSupply() / 1e12);
        }
        (uint256 venues,,) = meta.aycStatus();
        uint256 backing = _idle() + venues;
        uint256 residual = booked > backing ? booked - backing : 0;
        return residual > claim ? residual - claim : 0;
    }

    /// @dev Reprices the venue so the loss past the vault's claim is exactly past, USDC 6 dp
    function _impairPast(uint256 past) internal {
        uint256 claim = meta.aU() - meta.aResU();
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            if (c.terminated) continue;
            claim += c.hU + c.qU + (c.sU - c.rt.totalSupply() / 1e12);
        }
        _impair(claim + past);
        assertEq(_doorPast(), past, "the loss is placed exactly");
    }

    /// @dev A loss the equity covers, which a mark leaves pending
    function _pendLoss() internal {
        _impair(_lossCeiling() - 1_000e6);
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "the equity covers the loss");
        assertGt(_unbooked(), 0, "a loss is pending");
    }

    /// @dev Float reserved for a struck epoch, which the vault claim leaves out
    function _reserve() internal {
        uint256 queued = vault.balanceOf(lp) / 20;
        vm.prank(lp);
        vault.requestRedeem(queued, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();
        vault.fund();
    }

    function _refusesAtEveryRate(bytes memory err) internal {
        (uint256 lo, uint256 hi) = _band();
        uint256 mid = lo + (hi - lo) / 2;
        uint256[4] memory rates = [lo, mid, hi - 1, hi];
        for (uint256 i = 0; i < rates.length; i++) {
            vm.prank(curator);
            vm.expectRevert(err);
            keeper.terminateAt(id, rates[i]);
        }
    }
}

/// @notice The refusals of terminateAt: while a loss past the vault's claim stands, at any rate, and while a venue
/// that holds value does not answer. In both states a close at a chosen rate could pay the vault less than the loss
/// needs, or hide the loss behind a venue's last mark.
contract TerminateAtRefusalTest is TerminateAtRefusalFixture {
    // One day past the 21 days of price age the fixture's venue admits
    uint256 internal constant PAST_MAX_AGE = 22 days;
    // The freeze window the fixture's venue is listed with
    uint256 internal constant FIXTURE_FREEZE_WINDOW = 7 days;
    // The gas limits the floor test steps through: from above what a close uses, down in steps
    uint256 internal constant GAS_SCAN_TOP = 3_000_000;
    uint256 internal constant GAS_SCAN_BOTTOM = 100_000;
    uint256 internal constant GAS_SCAN_STEP = 50_000;

    function test_terminateAt_refusesEveryRateWhileALossIsPending() public {
        _pendLoss();
        _ready();
        _refusesAtEveryRate(abi.encodeWithSelector(Errors.Core__TerminateAtLossStands.selector, _doorPast()));
        assertFalse(meta.currency(id).terminated, "nothing closed");
    }

    /// @dev No mark has run on the loss yet, so no raise has placed it; the top the door would read is the one the
    /// raise would still change, and the door refuses it as it refuses every rate
    function test_terminateAt_refusesEveryRateWhileALossIsFresh() public {
        _impair(_lossCeiling() - 1_000e6);
        assertEq(meta.pendingLossSince(), 0, "no mark has seen the loss");
        _ready();
        _refusesAtEveryRate(abi.encodeWithSelector(Errors.Core__TerminateAtLossStands.selector, _doorPast()));
        assertFalse(meta.currency(id).terminated, "nothing closed");
        assertFalse(meta.currency(second).terminated, "the other currency is live");
    }

    /// @dev A struck epoch reserves float, which no loss is written against: the door counts the loss past the claim
    /// without it, and the reservation does not hide the loss
    function test_terminateAt_countsTheLossWithTheReservedFloatLeftOut() public {
        _reserve();
        assertGt(meta.aResU(), 0, "float is reserved");
        _pendLoss();
        _ready();
        _refusesAtEveryRate(abi.encodeWithSelector(Errors.Core__TerminateAtLossStands.selector, _doorPast()));
    }

    /// @dev The rounding allowance of the claim gates: a loss of exactly that much past the claim is dust and
    /// the close runs; one unit more is a loss and the close is refused
    function test_terminateAt_toleratesTheRoundingAllowanceAndNoMore() public {
        uint256 tol = PULL_ROUNDINGS_PER_CURRENCY * meta.currencyCount();
        _ready();
        (uint256 lo,) = _band();

        uint256 snap = vm.snapshotState();
        _impairPast(tol + 1);
        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__TerminateAtLossStands.selector, tol + 1));
        keeper.terminateAt(id, lo);
        vm.revertToState(snap);

        _impairPast(tol);
        vm.prank(curator);
        keeper.terminateAt(id, lo);
        assertTrue(meta.currency(id).terminated, "a loss within the allowance does not stop the close");
    }

    /// @dev The hidden loss: the venue stops answering after its value fell, so the mark reads it at its last mark and
    /// sees no loss. The door refuses at every rate; once the venue answers, the loss is seen and refused as a loss
    function test_terminateAt_refusesEveryRateWhileAVenueHoldingValueIsSilent() public {
        uint256 loss = _lossCeiling() - 1_000e6;
        _impair(loss);
        vm.mockCallRevert(address(adapter), abi.encodeWithSelector(adapter.valuationInUSDC.selector), "");
        assertEq(_doorPast(), 0, "the silence hides the loss");
        _ready();
        _refusesAtEveryRate(abi.encodeWithSelector(Errors.Core__TerminateAtVenueSilent.selector, address(adapter)));
        assertFalse(meta.currency(second).terminated, "the other currency is live");

        vm.clearMockedCalls();
        _impair(loss);
        _refusesAtEveryRate(abi.encodeWithSelector(Errors.Core__TerminateAtLossStands.selector, _doorPast()));
    }

    /// @dev Past its freeze window a silent venue is no longer frozen, but it still counts at its last mark, so a loss
    /// behind the silence is still unseen: the door refuses on the silence, not on the freeze
    function test_terminateAt_refusesAVenueStillSilentAfterItsFreezeWindow() public {
        vm.mockCallRevert(address(adapter), abi.encodeWithSelector(adapter.valuationInUSDC.selector), "");
        keeper.markYield();
        (, address[] memory silent, uint256 frozenInside) = meta.aycStatus();
        assertEq(silent.length, 1, "the venue reads untrusted");
        assertGt(frozenInside, 0, "inside the window its value is frozen");

        vm.warp(block.timestamp + FIXTURE_FREEZE_WINDOW + 1);
        (,, uint256 frozenPast) = meta.aycStatus();
        assertEq(frozenPast, 0, "past the window nothing is frozen");
        _ready();
        _refusesAtEveryRate(abi.encodeWithSelector(Errors.Core__TerminateAtVenueSilent.selector, address(adapter)));
        assertFalse(meta.currency(id).terminated, "nothing closed");
    }

    /// @dev The refusal reads every venue before the mark does, and holds its own floor on the gas left: one read of
    /// every venue's value, three capped calls each, with one frame more. Stepping the gas limit down from one that
    /// closes the currency, every short call runs out of gas outright or reverts with a floor error, and some revert
    /// with the refusal's own floor, which sits below the mark's
    function test_terminateAt_holdsItsOwnGasFloorAheadOfTheMarksFloor() public {
        _ready();
        (uint256 lo,) = _band();
        uint256 refusalFloor = _ceil64(_ceil64(AYC_VALUE_READS * TEST_READ_GAS));
        bool sawClose;
        bool sawRefusalFloor;
        for (uint256 limit = GAS_SCAN_TOP; limit >= GAS_SCAN_BOTTOM; limit -= GAS_SCAN_STEP) {
            uint256 snap = vm.snapshotState();
            vm.prank(curator);
            try keeper.terminateAt{gas: limit}(id, lo) {
                sawClose = true;
            } catch (bytes memory err) {
                if (err.length >= 4) {
                    assertEq(bytes4(err), Errors.AYC__GasBelowFloor.selector, "a short call reverts with a floor");
                    if (_floorRequired(err) == refusalFloor) sawRefusalFloor = true;
                }
            }
            vm.revertToState(snap);
        }
        assertTrue(sawClose, "the top of the scan closes the currency");
        assertTrue(sawRefusalFloor, "a lower limit is refused by the refusal's own floor");
    }

    /// @dev The gas each venue read is held to be given, rounded up through one 63/64 reserve
    function _ceil64(uint256 x) internal pure returns (uint256) {
        return Math.mulDiv(x, 64, 63, Math.Rounding.Ceil);
    }

    /// @dev The second word of an AYC__GasBelowFloor revert: the gas the path required
    function _floorRequired(bytes memory err) internal pure returns (uint256 required) {
        // memory-safe: reads one word inside the revert data
        assembly ("memory-safe") {
            required := mload(add(err, 68))
        }
    }

    /// @dev A stale venue reads at its last mark as a silent one does
    function test_terminateAt_refusesWhileAVenueHoldingValueIsStale() public {
        vm.mockCall(
            address(adapter),
            abi.encodeWithSelector(adapter.priceUpdatedAt.selector),
            abi.encode(block.timestamp - PAST_MAX_AGE)
        );
        _ready();
        _refusesAtEveryRate(abi.encodeWithSelector(Errors.Core__TerminateAtVenueSilent.selector, address(adapter)));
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

    function test_terminateAt_allowsTheCloseOnceTheVenueAnswersAgain() public {
        vm.mockCallRevert(address(adapter), abi.encodeWithSelector(adapter.valuationInUSDC.selector), "");
        _ready();
        (uint256 lo,) = _band();
        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__TerminateAtVenueSilent.selector, address(adapter)));
        keeper.terminateAt(id, lo);

        vm.clearMockedCalls();
        vm.prank(curator);
        keeper.terminateAt(id, lo);
        assertTrue(meta.currency(id).terminated, "the venue answers, so the close runs");
    }
}

/// @notice A venue that holds nothing does not stop the close when it does not answer
contract TerminateAtEmptyVenueTest is ForcedTerminationFixture {
    address internal guardian = makeAddr("guardian");
    address internal curator = makeAddr("curator");

    function setUp() public override {
        super.setUp();
        id = _open("NGN");
        governance.grantRole(governance.GUARDIAN_ROLE(), guardian, 0);
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);
    }

    function test_terminateAt_runsWhileAVenueHoldingNothingIsSilent() public {
        assertEq(meta.aycMarked(address(adapter)), 0, "nothing is deployed to the venue");
        vm.mockCallRevert(address(adapter), abi.encodeWithSelector(adapter.valuationInUSDC.selector), "");
        vm.mockCallRevert(address(adapter), abi.encodeWithSelector(adapter.principal.selector), "");
        (, address[] memory silent,) = meta.aycStatus();
        assertEq(silent.length, 1, "the venue reads untrusted");

        vm.startPrank(guardian);
        meta.cosignTermination(id);
        meta.pause(false, id, 7 days);
        vm.stopPrank();
        uint256 lo = Math.mulDiv(meta.currency(id).ft.totalSupply(), 1e18, meta.currency(id).rt.totalSupply());
        vm.prank(curator);
        keeper.terminateAt(id, lo);
        assertTrue(meta.currency(id).terminated, "a silent venue with no value is not a reason to wait");
    }
}
