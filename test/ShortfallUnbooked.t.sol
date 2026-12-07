// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Vm} from "@forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IRealizer} from "src/interfaces/core/IRealizer.sol";
import {ITerminator} from "src/interfaces/core/ITerminator.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {BackingBound} from "test/BackingBound.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {ForcedTerminationFixture} from "test/ForcedTermination.t.sol";

/// @notice The mark's unbooked shortfall is reported once per mark: by markYield, and by the declared and the
/// enforced close for the mark they make before closing. A close the raise forces reports through Realized and
/// emits no shortfall event of its own, so a sweep of several currencies is one report, never one per currency
abstract contract ShortfallFixture is ForcedTerminationFixture {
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

    // What the vault's own books absorb of a loss before it is a shortfall: the float, then each live currency's
    // hub, fee book and headroom, USDC (6 decimals). Nothing is reserved in these fixtures
    function _claimAll() internal view returns (uint256 claim) {
        claim = meta.aU();
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            if (c.terminated) continue;
            claim += c.hU + c.qU + _cU(meta, ids[i]);
        }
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
    // in: that mark finds no shortfall, so the door's event is the only log of the loss standing
    function test_declare_theNextMarkBooksTheLossAgainstTheTake() public {
        _impair(_claimAll() + PAST_CLAIM);
        _declare(id);
        assertEq(_unbooked(), PAST_CLAIM, "the close left the loss unbooked");

        vm.recordLogs();
        keeper.markYield();
        Tally memory t = _tally(vm.getRecordedLogs());

        assertEq(t.shortfalls, 0, "the take covers it, so the next mark has no shortfall to report");
        assertEq(_unbooked(), 0, "and the loss is booked");
        assertEq(meta.pendingLossSince(), 0, "with no record opened");
    }

    /*  the enforced door  */

    // The rule door closes through the same function and reports the same way
    function test_enforce_reportsTheShortfallTheCloseLeavesUnbooked() public {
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

        _impair(_claimAll() + PAST_CLAIM);

        vm.recordLogs();
        (outcome,) = keeper.enforceTermination(id);
        Tally memory t = _tally(vm.getRecordedLogs());

        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Closed), "the window ran out");
        assertTrue(meta.currency(id).terminated, "the close ran");
        assertEq(t.shortfalls, 1, "one report");
        assertEq(t.shortfall, PAST_CLAIM, "the loss past the vault's claim");
        assertEq(t.shortfall, _unbooked(), "which still stands after the close");
        assertEq(t.realizeds, 0, "an enforced close runs no raise");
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

    // A mark with no loss at all is silent
    function test_markYield_withNoLossReportsNothing() public {
        vm.recordLogs();
        keeper.markYield();
        assertEq(_tally(vm.getRecordedLogs()).shortfalls, 0, "no report");
    }

    // A loss past the claim that the pools can raise: the mark reports its shortfall, then the raise runs and
    // reports its own outcome. Both carry the same figure here, since the claim is spent and one venue fell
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
    // its shortfall once. The three closes inside the raise each make a mark of their own, and those report
    // nothing: one number, not three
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
        assertEq(t.shortfall, loss - claim, "the shortfall of the mark that began it");
        assertEq(t.realizeds, 1, "one raise report");
        assertLt(t.shortfallAt, t.firstTerminatedAt, "the report precedes the closes");
    }

    // A raise started without a mark (the keeper's realizeForLoss) closes the same three and reports through
    // Realized alone: no mark ran, so there is no mark shortfall to report
    function test_realizeForLoss_aSweepReportsThroughRealizedAlone() public {
        uint256 loss = BackingBound.mU(meta, ids) - _idle() - 1e6;
        assertGt(loss, _lossCeiling(), "past the equity of every currency");
        _impair(loss);

        vm.recordLogs();
        keeper.realizeForLoss();
        Tally memory t = _tally(vm.getRecordedLogs());

        assertEq(t.terminateds, ids.length, "three closes");
        assertEq(t.realizeds, 1, "one raise report");
        assertEq(t.shortfalls, 0, "and no per-close shortfall report");
    }
}
