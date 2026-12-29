// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Vm} from "@forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IRealizer} from "src/interfaces/core/IRealizer.sol";
import {ITerminator} from "src/interfaces/core/ITerminator.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {BackingBound} from "test/BackingBound.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {ForcedTerminationFixture} from "test/ForcedTermination.t.sol";
import {PendingLossFixture} from "test/PendingLossWindow.t.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice The loss standing past the vault's claim is reported once per mark: by markYield, and by the declared and
/// the enforced close for the mark they make before closing. The figure is a level read off the books, so each
/// venue's fall counts once. A close the raise forces reports through Realized and emits no event of its own, so a
/// sweep of several currencies is one report, never one per currency
abstract contract ShortfallLogs is ForcedTerminationFixture {
    // A loss past the vault's claim that the pools can raise, USDC (6 decimals)
    uint256 internal constant PAST_CLAIM = 5_000e6;

    struct Tally {
        uint256 shortfalls;
        uint256 shortfall;
        uint256 shortfallAt;
        uint256 realizeds;
        uint256 realizedResidual;
        uint256 realizedAt;
        uint256 terminateds;
        uint256 firstTerminatedAt;
    }

    // What the vault's own books absorb of a loss before it stands past the claim: the float, then each live
    // currency's hub, fee book and headroom, USDC (6 decimals). Nothing is reserved in these fixtures
    function _claimAll() internal view returns (uint256 claim) {
        claim = meta.aU();
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            if (c.terminated) continue;
            claim += c.hU + c.qU + _cU(meta, ids[i]);
        }
    }

    // The loss standing past the claim right now, read from the books, USDC (6 decimals). Independent of the
    // marks: it is the books less the backing less the claim
    function _pastClaim() internal view returns (uint256) {
        uint256 gap = _unbooked();
        uint256 claim = _claimAll();
        return gap > claim ? gap - claim : 0;
    }

    // Thins the ssAMM book of id under its theta floor, starts the breach clock and lets the grace window run out,
    // so the next enforceTermination closes it
    function _breachUntilDue() internal {
        ssAMMHook hook = ssAMMHook(address(meta.currency(id).ssammKey.hooks));
        (uint256 r0, uint256 r1) = hook.reserves();
        uint256 standing = meta.theta(id);
        uint256 target = THETA_MIN / 2;
        vm.mockCall(
            address(hook),
            abi.encodeWithSelector(ssAMMHook.reserves.selector),
            abi.encode(Math.mulDiv(r0, target, standing), Math.mulDiv(r1, target, standing))
        );
        assertLt(meta.theta(id), THETA_MIN, "theta is under its floor");

        (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(id);
        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Checkpointed), "the first call starts the clock");
        vm.warp(block.timestamp + GRACE_WINDOW + 1);
    }

    function _tally(Vm.Log[] memory logs) internal view returns (Tally memory t) {
        t.shortfallAt = type(uint256).max;
        t.realizedAt = type(uint256).max;
        t.firstTerminatedAt = type(uint256).max;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(meta) || logs[i].topics.length == 0) continue;
            bytes32 topic = logs[i].topics[0];
            if (topic == IRealizer.ShortfallUnbooked.selector) {
                t.shortfalls++;
                t.shortfall = abi.decode(logs[i].data, (uint256));
                t.shortfallAt = i;
            } else if (topic == IRealizer.Realized.selector) {
                t.realizeds++;
                (t.realizedResidual,,) = abi.decode(logs[i].data, (uint256, uint256, uint256));
                t.realizedAt = i;
            } else if (topic == ITerminator.Terminated.selector) {
                if (t.terminateds == 0) t.firstTerminatedAt = i;
                t.terminateds++;
            }
        }
    }
}

/// @notice Three live currencies over one venue
abstract contract ShortfallFixture is ShortfallLogs {
    function setUp() public virtual override {
        super.setUp();
        fundUSDC(lp, 2 * PROVISION);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), 2 * PROVISION);
        vault.deposit(2 * PROVISION, lp);
        vm.stopPrank();
        _open("NGN");
        _open("NGN2");
        _open("NGN3");
        id = ids[0];
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
    }

    function _declare(bytes32 cid) internal {
        address guardian = makeAddr("guardian");
        governance.grantRole(governance.GUARDIAN_ROLE(), guardian, 0);
        vm.prank(guardian);
        meta.cosignTermination(cid);
        address curator = makeAddr("curator");
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);
        vm.prank(curator);
        keeper.declareTermination(cid);
    }
}

contract ShortfallUnbookedTest is ShortfallFixture {
    /*  the declared door  */

    // A declared close whose final mark leaves a loss past the vault's claim reports exactly that loss, once, and
    // the close books none of it: the books still exceed the backing by the number the event carries
    function test_declare_reportsTheShortfallTheCloseLeavesUnbooked() public {
        uint256 claim = _claimAll();
        _impair(claim + PAST_CLAIM);

        vm.recordLogs();
        _declare(id);
        Tally memory t = _tally(vm.getRecordedLogs());

        assertTrue(meta.currency(id).terminated, "the close ran");
        assertEq(t.terminateds, 1, "one currency closed");
        assertEq(t.shortfalls, 1, "one report");
        assertEq(t.shortfall, PAST_CLAIM, "the loss past the vault's claim");
        assertEq(t.shortfall, _unbooked(), "which is what still stands unbooked after the close");
        assertEq(t.realizeds, 0, "a declared close runs no raise");
        assertLt(t.firstTerminatedAt, t.shortfallAt, "the report follows the close it is made at");
    }

    // The smallest residual is reported and one unit less is not
    function test_declare_theClaimIsTheEdge() public {
        uint256 claim = _claimAll();
        uint256 snap = vm.snapshotState();

        _impair(claim);
        vm.recordLogs();
        _declare(id);
        assertEq(_tally(vm.getRecordedLogs()).shortfalls, 0, "a loss the claim absorbs whole reports nothing");
        assertEq(_unbooked(), 0, "and nothing stands unbooked");

        vm.revertToState(snap);
        vm.clearMockedCalls();
        _impair(claim + 1);
        vm.recordLogs();
        _declare(id);
        Tally memory t = _tally(vm.getRecordedLogs());
        assertEq(t.shortfalls, 1, "one unit past the claim reports");
        assertEq(t.shortfall, 1, "the one unit");
    }

    // With no loss at all the close is silent
    function test_declare_aCleanMarkReportsNothing() public {
        vm.recordLogs();
        _declare(id);
        Tally memory t = _tally(vm.getRecordedLogs());
        assertEq(t.terminateds, 1, "the close ran");
        assertEq(t.shortfalls, 0, "no loss, no report");
    }

    // The report is the door's own mark and the close leaves the pending-loss record to the next mark: a door
    // that books nothing opens nothing
    function test_declare_theReportDoesNotOpenThePendingLossRecord() public {
        _impair(_claimAll() + PAST_CLAIM);
        _declare(id);
        assertEq(meta.pendingLossSince(), 0, "the close opens no record");
    }

    // What the close left unbooked is booked by the next mark against the float the closed currency's take paid
    // in: that mark finds nothing standing past the claim, so it reports nothing
    function test_declare_theNextMarkBooksTheLossAgainstTheTake() public {
        _impair(_claimAll() + PAST_CLAIM);
        _declare(id);
        assertEq(_unbooked(), PAST_CLAIM, "the close left the loss unbooked");

        vm.recordLogs();
        keeper.markYield();
        Tally memory t = _tally(vm.getRecordedLogs());

        assertEq(t.shortfalls, 0, "the take covers it, so the next mark has nothing past the claim to report");
        assertEq(_unbooked(), 0, "and the loss is booked");
        assertEq(meta.pendingLossSince(), 0, "with no record opened");
    }

    /*  the enforced door  */

    // The rule door closes through the same function and reports the same way
    function test_enforce_reportsTheShortfallTheCloseLeavesUnbooked() public {
        _breachUntilDue();
        _impair(_claimAll() + PAST_CLAIM);

        vm.recordLogs();
        (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(id);
        Tally memory t = _tally(vm.getRecordedLogs());

        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Closed), "the window ran out");
        assertTrue(meta.currency(id).terminated, "the close ran");
        assertEq(t.shortfalls, 1, "one report");
        assertEq(t.shortfall, PAST_CLAIM, "the loss past the vault's claim");
        assertEq(t.shortfall, _unbooked(), "which still stands after the close");
        assertEq(t.realizeds, 0, "an enforced close runs no raise");
    }

    // The claim is the edge at the enforced door as well
    function test_enforce_theClaimIsTheEdge() public {
        _breachUntilDue();
        uint256 claim = _claimAll();
        uint256 snap = vm.snapshotState();

        _impair(claim);
        vm.recordLogs();
        keeper.enforceTermination(id);
        assertTrue(meta.currency(id).terminated, "the close ran");
        assertEq(_tally(vm.getRecordedLogs()).shortfalls, 0, "a loss the claim absorbs whole reports nothing");

        // The mocks stay: the thinned book is what makes the close due, and the next impairment replaces the first
        vm.revertToState(snap);
        _impair(claim + 1);
        vm.recordLogs();
        keeper.enforceTermination(id);
        Tally memory t = _tally(vm.getRecordedLogs());
        assertEq(t.shortfalls, 1, "one unit past the claim reports");
        assertEq(t.shortfall, 1, "the one unit");
    }

    /*  the mark  */

    // A mark whose vault claim covers the loss reports nothing and raises nothing
    function test_markYield_aLossTheClaimAbsorbsWholeReportsNothing() public {
        _impair(_claimAll() - 1_000e6);
        vm.recordLogs();
        keeper.markYield();
        Tally memory t = _tally(vm.getRecordedLogs());
        assertEq(t.shortfalls, 0, "absorbed whole, nothing to report");
        assertEq(t.realizeds, 0, "and no raise");
        assertEq(_unbooked(), 0, "the loss is booked");
    }

    // The claim is the edge at the mark: equal to it reports nothing, one unit past it reports one unit
    function test_markYield_theClaimIsTheEdge() public {
        uint256 claim = _claimAll();
        uint256 snap = vm.snapshotState();

        _impair(claim);
        vm.recordLogs();
        keeper.markYield();
        assertEq(_tally(vm.getRecordedLogs()).shortfalls, 0, "a loss the claim absorbs whole reports nothing");
        assertEq(_unbooked(), 0, "and nothing stands unbooked");

        vm.revertToState(snap);
        vm.clearMockedCalls();
        _impair(claim + 1);
        vm.recordLogs();
        keeper.markYield();
        Tally memory t = _tally(vm.getRecordedLogs());
        assertEq(t.shortfalls, 1, "one unit past the claim reports");
        assertEq(t.shortfall, 1, "the one unit");
    }

    // A mark with no loss at all is silent
    function test_markYield_withNoLossReportsNothing() public {
        vm.recordLogs();
        keeper.markYield();
        assertEq(_tally(vm.getRecordedLogs()).shortfalls, 0, "no report");
    }

    // A loss past the claim that the pools can raise: the mark reports it, then the raise runs and reports its own
    // outcome. Both carry the same figure here, since the claim is spent and one venue fell
    function test_markYield_reportsTheShortfallBeforeTheRaise() public {
        _impair(_claimAll() + PAST_CLAIM);
        vm.recordLogs();
        keeper.markYield();
        Tally memory t = _tally(vm.getRecordedLogs());

        assertEq(t.shortfalls, 1, "one report");
        assertEq(t.shortfall, PAST_CLAIM, "the loss past the vault's claim");
        assertEq(t.realizeds, 1, "the raise ran once");
        assertEq(t.realizedResidual, t.shortfall, "and read the same loss");
        assertLt(t.shortfallAt, t.realizedAt, "the mark's report comes first");
        assertEq(t.terminateds, 0, "the equity covers it, so nothing closes");
    }

    /*  the sweep  */

    // The loss passes every currency's equity, so one mark closes all three. The mark that began the raise reports
    // the loss once. The three closes inside the raise each make a mark of their own, and those report nothing:
    // one number, not three
    function test_markYield_aSweepOfSeveralCurrenciesReportsOnce() public {
        uint256 claim = _claimAll();
        uint256 loss = BackingBound.mU(meta, ids) - _idle() - 1e6;
        assertGt(loss, _lossCeiling(), "past the equity of every currency");
        assertGt(loss, claim, "and past the vault's claim");
        _impair(loss);

        vm.recordLogs();
        keeper.markYield();
        Tally memory t = _tally(vm.getRecordedLogs());

        for (uint256 i = 0; i < ids.length; i++) {
            assertTrue(meta.currency(ids[i]).terminated, "every currency closed");
        }
        assertEq(t.terminateds, ids.length, "three closes");
        assertEq(t.shortfalls, 1, "one report for the sweep, not one per close");
        assertEq(t.shortfall, loss - claim, "the loss past the claim of the mark that began it");
        assertEq(t.realizeds, 1, "one raise report");
        assertLt(t.shortfallAt, t.firstTerminatedAt, "the report precedes the closes");
    }

    // A raise started without a mark (the keeper's realizeForLoss) closes the same three and reports through
    // Realized alone: no mark ran, so there is no mark to report
    function test_realizeForLoss_aSweepReportsThroughRealizedAlone() public {
        uint256 loss = BackingBound.mU(meta, ids) - _idle() - 1e6;
        assertGt(loss, _lossCeiling(), "past the equity of every currency");
        _impair(loss);

        vm.recordLogs();
        keeper.realizeForLoss();
        Tally memory t = _tally(vm.getRecordedLogs());

        assertEq(t.terminateds, ids.length, "three closes");
        assertEq(t.realizeds, 1, "one raise report");
        assertEq(t.shortfalls, 0, "and no per-close report");
    }
}

/// @notice Two venues that fall in one mark. Each venue's own loss is capped by the whole gap between the books and
/// the backing, so a sum over the venues counts what the first one left unplaced again; the event must carry the
/// loss past the claim exactly once
contract ShortfallTwoVenuesTest is ShortfallFixture {
    // Unbooked backing sent to the core and placed at the second venue, USDC (6 decimals)
    uint256 internal constant SLACK = 10_000e6;

    ERC4626Adapter internal adapter2;

    function setUp() public override {
        super.setUp();
        adapter2 = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(
            address(adapter2),
            DataTypes.AdmissionParams(
                SLACK, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        fundUSDC(address(meta), _idle() + SLACK);
        meta.deployIdle(address(adapter2), SLACK);
    }

    function _mockValue(address venue, uint256 v) internal {
        vm.mockCall(venue, abi.encodeWithSelector(BaseAYCAdapter.valuationInUSDC.selector), abi.encode(v));
    }

    // Venue 0 falls f0 and venue 1 falls f1. Returns the loss past the claim that the books show before any mark
    function _fall(uint256 f0, uint256 f1) internal returns (uint256 past) {
        _mockValue(address(adapter), adapter.valuationInUSDC() - f0);
        _mockValue(address(adapter2), adapter2.valuationInUSDC() - f1);
        past = _pastClaim();
    }

    // The slack in front of the loss: backing the books do not count, USDC (6 decimals)
    function _slack() internal view returns (uint256) {
        return BackingBound.valueAum(meta) - BackingBound.mU(meta, ids);
    }

    // The first venue's fall passes the whole gap, so the second venue's fall adds nothing to the loss: the event
    // carries the loss once and equals what the raise reads in the same transaction
    function test_markYield_twoVenuesWithSlackReportTheLossOnce() public {
        assertGt(_slack(), 0, "backing slack stands in front of any loss");
        uint256 past = _fall(_claimAll() + 15_000e6, 9_000e6);
        assertGt(past, 0, "a loss stands past the claim");

        vm.recordLogs();
        keeper.markYield();
        Tally memory t = _tally(vm.getRecordedLogs());

        assertEq(t.shortfalls, 1, "one report");
        assertEq(t.shortfall, past, "the loss past the claim, with the second venue's fall counted once");
        assertEq(t.realizeds, 1, "the raise ran");
        assertEq(t.realizedResidual, past, "and read the same loss");
    }

    // With the slack spent by the first venue, both venues' falls stand in front of the claim and the report is
    // the whole loss, not the last venue's share of it
    function test_markYield_twoVenuesWithNoSlackReportTheWholeLoss() public {
        uint256 past = _fall(_claimAll() + _slack() + 4_000e6, 3_000e6);

        vm.recordLogs();
        keeper.markYield();
        Tally memory t = _tally(vm.getRecordedLogs());

        assertEq(past, 7_000e6, "both falls stand past the claim");
        assertEq(t.shortfalls, 1, "one report");
        assertEq(t.shortfall, past, "the whole loss, not the last venue's share");
    }

    function test_declare_twoVenuesWithSlackReportTheLossOnce() public {
        uint256 past = _fall(_claimAll() + 15_000e6, 9_000e6);

        vm.recordLogs();
        _declare(id);
        Tally memory t = _tally(vm.getRecordedLogs());

        assertEq(t.shortfalls, 1, "one report");
        assertEq(t.shortfall, past, "the loss past the claim, with the second venue's fall counted once");
        assertEq(t.shortfall, _unbooked(), "which is what stands unbooked after the close");
    }

    function test_declare_twoVenuesWithNoSlackReportTheWholeLoss() public {
        uint256 past = _fall(_claimAll() + _slack() + 4_000e6, 3_000e6);

        vm.recordLogs();
        _declare(id);
        Tally memory t = _tally(vm.getRecordedLogs());

        assertEq(t.shortfalls, 1, "one report");
        assertEq(t.shortfall, past, "the whole loss");
    }

    function test_enforce_twoVenuesWithSlackReportTheLossOnce() public {
        _breachUntilDue();
        uint256 past = _fall(_claimAll() + 15_000e6, 9_000e6);

        vm.recordLogs();
        keeper.enforceTermination(id);
        Tally memory t = _tally(vm.getRecordedLogs());

        assertTrue(meta.currency(id).terminated, "the close ran");
        assertEq(t.shortfalls, 1, "one report");
        assertEq(t.shortfall, past, "the loss past the claim, with the second venue's fall counted once");
        assertEq(t.shortfall, _unbooked(), "which is what stands unbooked after the close");
    }
}

/// @notice One live currency, where a loss the pools cannot raise stays pending
contract ShortfallSingleTest is PendingLossFixture, ShortfallLogs {
    uint256 internal constant WRITE_DOWN_LEAD = 1 days;
    uint256 internal constant FREEZE = 7 days;

    function setUp() public override {
        super.setUp();
        _openNgn();
    }

    // A loss that stays unbooked is a level: every later mark reports it again, with the figure standing at that
    // mark, so the reports are never to be added
    function test_declare_aStandingLossIsReportedAgainByTheNextMark() public {
        // All but one USDC of the venue is gone, so the loss is far past the claim and past what the take covers
        uint256 loss = BackingBound.mU(meta, ids) - _idle() - 1e6;
        uint256 claim = _claimAll();
        _impair(loss);

        vm.recordLogs();
        _declare(id);
        Tally memory first = _tally(vm.getRecordedLogs());
        assertEq(first.shortfalls, 1, "the close reports");
        assertEq(first.shortfall, loss - claim, "the loss past the claim");

        uint256 standing = _pastClaim();
        assertGt(standing, 0, "the close's take does not cover it");
        assertEq(_claimAll(), meta.aU(), "no live currency is left to absorb it");

        vm.recordLogs();
        keeper.markYield();
        Tally memory second = _tally(vm.getRecordedLogs());

        assertEq(second.shortfalls, 1, "the next mark reports it again");
        assertEq(second.shortfall, standing, "at the figure that stands at that mark");
        assertLt(second.shortfall, first.shortfall, "which is the level left, not a new loss");
    }

    // A mark that reports while a pending-loss record is open: the record does not silence the event
    function test_markYield_reportsWhileAPendingLossRecordIsOpen() public {
        uint256 stamp = _leavePending();
        uint256 standing = _pastClaim();
        assertGt(standing, 0, "a loss stands past the claim");
        vm.warp(stamp + 1 days);

        vm.recordLogs();
        keeper.markYield();
        Tally memory t = _tally(vm.getRecordedLogs());

        assertEq(meta.pendingLossSince(), stamp, "the record is still open");
        assertEq(t.shortfalls, 1, "the mark reports");
        assertEq(t.shortfall, standing, "the loss that stands");
    }

    // A write-down moves the venue's watermark to its figure, so the remainder its own raise could not place sits
    // under no watermark: the mark that follows has no per-venue shortfall and still raises. That raise is reported
    // first
    function test_markYield_aRaiseTheWriteDownRemainderCausesIsReportedFirst() public {
        // The venue goes silent and a mark stamps it
        vm.mockCallRevert(address(adapter), abi.encodeWithSelector(BaseAYCAdapter.valuationInUSDC.selector), "");
        keeper.markYield();
        vm.warp(block.timestamp + FREEZE - WRITE_DOWN_LEAD);

        // The Curator writes the venue down to a figure that leaves a remainder the pools cannot raise
        uint256 w = BackingBound.mU(meta, ids) - _idle() - (_lossCeiling() - ROOM);
        keeper.writeDown(address(adapter), w, keccak256("evidence"));
        assertGt(meta.pendingLossSince(), 0, "the write-down's raise left a record");
        assertFalse(meta.currency(id).terminated, "the equity covers the loss");

        // The venue answers again, at the written-down figure: no fall below the watermark
        vm.clearMockedCalls();
        vm.mockCall(address(adapter.vault()), abi.encodeWithSelector(IERC4626.previewRedeem.selector), abi.encode(w));
        uint256 standing = _pastClaim();
        assertGt(standing, 0, "a remainder stands past the claim");

        vm.recordLogs();
        keeper.markYield();
        Tally memory t = _tally(vm.getRecordedLogs());

        assertEq(t.realizeds, 1, "the mark raises");
        assertEq(t.shortfalls, 1, "and reports the remainder");
        assertEq(t.shortfall, standing, "at the figure that stands");
        assertLt(t.shortfallAt, t.realizedAt, "before the raise");
    }
}
