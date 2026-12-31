// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {ITerminator} from "src/interfaces/core/ITerminator.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice The Curator's setter for a currency's theta floor, against a real core: the role and the delay it
/// runs behind, the Guardian's cancel, the band, the refusals, the event, and the breach clock across a change.
/// Theta moves here only the way it can in production: a Guarantor withdrawal lowers it
/// @dev One currency on a Base fork, with a one-day withdrawal cooldown. The test contract holds every role at
/// no delay, so it admits the currency and makes the immediate calls; a second Curator holds the role behind a
/// two-day delay, and a Guardian is appointed for the cancel
contract ThetaMinSetterTest is ForkFixture {
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant GAMMA_20BPS = 0.002e18;
    uint32 internal constant CURATOR_DELAY = 2 days;

    MetaVifi internal meta;
    bytes32 internal id;
    address internal delayedCurator = makeAddr("delayedCurator");
    address internal guardianOnly = makeAddr("guardianOnly");
    address internal stranger = makeAddr("stranger");

    function setUp() public override {
        super.setUp();
        hookTau = 1 days;
        meta = _deployGovernedCore(RR_MAX);
        meta.setVault(lp);
        ViFiFactory factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);

        uint256 float_ = 2 * PROVISION;
        fundUSDC(lp, float_);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), float_);
        meta.putFloat(float_);
        vm.stopPrank();

        id = _admit(_params("NGN", THETA_MIN));
        governance.grantRole(governance.CURATOR_ROLE(), delayedCurator, CURATOR_DELAY);
        governance.grantRole(governance.GUARDIAN_ROLE(), guardianOnly, 0);
    }

    function _params(string memory name, uint256 thetaMin) internal returns (ViFiFactory.CurrencyParams memory) {
        return ViFiFactory.CurrencyParams({
            currencyName: name,
            rwaFiat: Addresses.CNGN,
            rateSource: _gateFor(name),
            issuer: issuer,
            provision: PROVISION,
            premium: PREMIUM,
            buffer: 0.5e18,
            gamma: GAMMA_20BPS,
            thetaMin: thetaMin,
            alphaBps: ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: 0,
            ssammHook: address(_deployHookFor(SSAMM_A)),
            varqHook: address(_deployVARQHookFor()),
            vpammFee: 0,
            vpammTickSpacing: 60
        });
    }

    /// @dev The Issuer withdraws `bps` of its shares through the cooldown, a real withdrawal, so theta falls by
    /// that share of the pool
    function _issuerWithdraws(uint256 bps) internal {
        ssAMMHook h = ssAMMHook(address(meta.currency(id).ssammKey.hooks));
        uint256 shares = h.shares(issuer) * bps / 10_000;
        vm.prank(issuer);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, shares);
        vm.warp(unlockAt);
        vm.prank(issuer);
        keeper.removeLiquidity(id, 0, 0);
    }

    /*  the role and the delay  */

    /// @notice Nobody but the Curator, through the governance queue, moves a floor: a delayed Curator calling
    /// directly, the Guardian, and a stranger are all refused with the core's own error
    function test_setThetaMin_refusesEveryCallerButAnImmediateCurator() public {
        address[3] memory callers = [delayedCurator, guardianOnly, stranger];
        for (uint256 i = 0; i < callers.length; i++) {
            vm.prank(callers[i]);
            vm.expectRevert(
                abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, callers[i], MetaVifi.setThetaMin.selector)
            );
            meta.setThetaMin(id, 0.2e18);
        }
        assertEq(meta.thetaMinOf(id), THETA_MIN, "nothing moved");
    }

    /// @notice A scheduled change is refused one second early and lands after the Curator delay, and the
    /// event names the old and the new floor
    function test_setThetaMin_runsBehindTheCuratorDelay() public {
        SafeBatch.Call[] memory calls = Deploy.setThetaMinCall(meta, id, 0.2e18);

        vm.prank(delayedCurator);
        governance.schedule(calls[0].to, calls[0].data, 0);
        assertEq(meta.thetaMinOf(id), THETA_MIN, "unchanged while queued");

        vm.warp(vm.getBlockTimestamp() + CURATOR_DELAY - 1);
        vm.prank(delayedCurator);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessManager.AccessManagerNotReady.selector,
                keccak256(abi.encode(delayedCurator, calls[0].to, calls[0].data))
            )
        );
        governance.execute(calls[0].to, calls[0].data);

        vm.warp(vm.getBlockTimestamp() + 1);
        vm.expectEmit(true, false, false, true, address(meta));
        emit ITerminator.ThetaMinSet(id, THETA_MIN, 0.2e18);
        vm.prank(delayedCurator);
        governance.execute(calls[0].to, calls[0].data);
        assertEq(meta.thetaMinOf(id), 0.2e18, "the floor moved after the delay");
    }

    /// @notice The Guardian cancels a queued change, and it can no longer run
    function test_setThetaMin_theGuardianCancelsItWhileItWaits() public {
        SafeBatch.Call[] memory calls = Deploy.setThetaMinCall(meta, id, 0.2e18);
        vm.prank(delayedCurator);
        governance.schedule(calls[0].to, calls[0].data, 0);

        vm.prank(guardianOnly);
        governance.cancel(delayedCurator, calls[0].to, calls[0].data);

        vm.warp(vm.getBlockTimestamp() + CURATOR_DELAY);
        vm.prank(delayedCurator);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessManager.AccessManagerNotScheduled.selector,
                keccak256(abi.encode(delayedCurator, calls[0].to, calls[0].data))
            )
        );
        governance.execute(calls[0].to, calls[0].data);
        assertEq(meta.thetaMinOf(id), THETA_MIN, "the veto held");
    }

    /// @notice The Curator with no delay changes the floor at once, and the event carries the old and the new
    function test_setThetaMin_emitsTheOldAndTheNewFloor() public {
        vm.expectEmit(true, false, false, true, address(meta));
        emit ITerminator.ThetaMinSet(id, THETA_MIN, 0.25e18);
        meta.setThetaMin(id, 0.25e18);
        assertEq(meta.thetaMinOf(id), 0.25e18);

        vm.expectEmit(true, false, false, true, address(meta));
        emit ITerminator.ThetaMinSet(id, 0.25e18, 0.25e18);
        meta.setThetaMin(id, 0.25e18);
    }

    /*  the band and the refusals  */

    function test_setThetaMin_acceptsBothEdgesOfTheBand() public {
        meta.setThetaMin(id, THETA_MIN_FLOOR);
        assertEq(meta.thetaMinOf(id), THETA_MIN_FLOOR, "the floor of the band");
        meta.setThetaMin(id, THETA_MIN_CEILING);
        assertEq(meta.thetaMinOf(id), THETA_MIN_CEILING, "the ceiling of the band");
    }

    function test_setThetaMin_refusesAFloorOneOutsideTheBand() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.Core__ThetaMinOutOfRange.selector, THETA_MIN_FLOOR - 1, THETA_MIN_FLOOR, THETA_MIN_CEILING
            )
        );
        meta.setThetaMin(id, THETA_MIN_FLOOR - 1);

        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.Core__ThetaMinOutOfRange.selector, THETA_MIN_CEILING + 1, THETA_MIN_FLOOR, THETA_MIN_CEILING
            )
        );
        meta.setThetaMin(id, THETA_MIN_CEILING + 1);

        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__ThetaMinOutOfRange.selector, 0, THETA_MIN_FLOOR, THETA_MIN_CEILING)
        );
        meta.setThetaMin(id, 0);
        assertEq(meta.thetaMinOf(id), THETA_MIN, "nothing moved");
    }

    function test_setThetaMin_refusesAnUnknownCurrency() public {
        bytes32 unknown = keccak256("XXX");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, unknown));
        meta.setThetaMin(unknown, 0.2e18);
    }

    function test_setThetaMin_refusesATerminatedCurrency() public {
        meta.cosignTermination(id);
        keeper.declareTermination(id);
        assertTrue(meta.currency(id).terminated, "not vacuous: the currency is closed");

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id));
        meta.setThetaMin(id, 0.2e18);
    }

    /// @notice The floor is per currency: moving one leaves another's alone
    function test_setThetaMin_movesOnlyTheNamedCurrency() public {
        _fillMore();
        bytes32 other = _admit(_params("GHS", THETA_MIN));
        meta.setThetaMin(id, 0.3e18);
        assertEq(meta.thetaMinOf(id), 0.3e18);
        assertEq(meta.thetaMinOf(other), THETA_MIN, "the other currency keeps its floor");
    }

    function _fillMore() internal {
        fundUSDC(lp, PROVISION + PROVISION / 50);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), PROVISION + PROVISION / 50);
        meta.putFloat(PROVISION + PROVISION / 50);
        vm.stopPrank();
    }

    /// @notice The gas of one floor change on a sound currency, which measures theta twice
    function test_gas_setThetaMin() public {
        meta.setThetaMin(id, 0.2e18);
        vm.snapshotGasLastCall("setThetaMin");
    }

    /*  the breach clock across a change  */

    /// @notice Raising the floor over the live theta starts a fresh stretch at the call and holds the vault's
    /// gate, and the close is not due until a full grace window of net breach has passed
    function test_setThetaMin_aRaisedFloorNeverClosesBeforeAFullGraceWindow() public {
        _issuerWithdraws(7_000);
        assertApproxEqRel(meta.theta(id), 0.3e18, 1e9, "a withdrawal took the book to about 30%");
        assertEq(meta.thetaBreachedAtOf(id), 0, "above the 10% floor: no breach");
        assertFalse(meta.terminationPending(), "and the gate is open");

        meta.setThetaMin(id, 0.5e18);
        uint256 raisedAt = vm.getBlockTimestamp();
        assertEq(meta.thetaBreachedAtOf(id), raisedAt, "the raise started the clock at the call");
        assertTrue(meta.terminationPending(), "and shut the gate");

        vm.warp(raisedAt + GRACE_WINDOW - 1);
        (DataTypes.ThetaOutcome early,) = keeper.enforceTermination(id);
        assertEq(uint256(early), uint256(DataTypes.ThetaOutcome.Curing), "one second short of the window");
        assertFalse(meta.currency(id).terminated);

        vm.warp(raisedAt + GRACE_WINDOW);
        (DataTypes.ThetaOutcome due,) = keeper.enforceTermination(id);
        assertEq(uint256(due), uint256(DataTypes.ThetaOutcome.Closed), "a full window of net breach closes it");
        assertTrue(meta.currency(id).terminated);
    }

    /// @notice The time already spent below the old floor stays on the record when the floor moves while
    /// theta is still below it, in both directions
    function test_setThetaMin_keepsTheBreachTimeAlreadyRecorded() public {
        _issuerWithdraws(9_500);
        assertLt(meta.theta(id), THETA_MIN, "not vacuous: theta is under the floor");
        uint256 breachedAt = meta.thetaBreachedAtOf(id);
        assertEq(breachedAt, vm.getBlockTimestamp(), "the withdrawal opened the record");

        vm.warp(breachedAt + 3 days);
        meta.setThetaMin(id, 0.5e18);
        assertEq(meta.thetaBreachedAtOf(id), breachedAt, "a raise keeps the record's start");

        vm.warp(breachedAt + GRACE_WINDOW - 1);
        (DataTypes.ThetaOutcome early,) = keeper.enforceTermination(id);
        assertEq(uint256(early), uint256(DataTypes.ThetaOutcome.Curing), "one second short of the original window");

        vm.warp(breachedAt + GRACE_WINDOW);
        (DataTypes.ThetaOutcome due,) = keeper.enforceTermination(id);
        assertEq(uint256(due), uint256(DataTypes.ThetaOutcome.Closed), "due on the original schedule");
    }

    /// @notice Lowering the floor under the live theta lifts the breach: the three days on record run down at
    /// half speed from the call, so the close is not due at the old date
    function test_setThetaMin_aLoweredFloorStopsTheClockAndRunsTheRecordDown() public {
        _issuerWithdraws(9_500);
        uint256 breachedAt = meta.thetaBreachedAtOf(id);
        vm.warp(breachedAt + 3 days);

        meta.setThetaMin(id, THETA_MIN_FLOOR);
        uint256 loweredAt = vm.getBlockTimestamp();
        assertGe(meta.theta(id), THETA_MIN_FLOOR, "not vacuous: theta is over the lowered floor");
        assertFalse(meta.terminationPending(), "three days of record is under half the window: the gate is open");

        vm.warp(breachedAt + GRACE_WINDOW);
        (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(id);
        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Curing), "the old date closes nothing");
        assertFalse(meta.currency(id).terminated);
        assertEq(loweredAt, breachedAt + 3 days);
    }

    /// @notice A raise over a record that is still running down resumes the time saved on it, less the recovery
    /// already earned: three days on record, a lowered floor and a day of recovery leave two and a half days, so
    /// the raise makes the close due four and a half days after it, not a full window
    function test_setThetaMin_aRaiseOverARecoveringRecordResumesTheSavedTime() public {
        _issuerWithdraws(9_500);
        uint256 breachedAt = meta.thetaBreachedAtOf(id);
        vm.warp(breachedAt + 3 days);
        meta.setThetaMin(id, THETA_MIN_FLOOR);
        assertGe(meta.theta(id), THETA_MIN_FLOOR, "not vacuous: the lowered floor ends the stretch");

        vm.warp(breachedAt + 4 days);
        meta.setThetaMin(id, 0.5e18);
        uint256 raisedAt = vm.getBlockTimestamp();
        assertLt(meta.theta(id), 0.5e18, "not vacuous: the raise puts theta under the floor again");
        assertEq(meta.thetaBreachedAtOf(id), breachedAt, "the saved record is the one that resumes");

        // A day of recovery runs half a day off the three on record.
        uint256 remaining = GRACE_WINDOW - (3 days - 12 hours);
        assertEq(remaining, 4 days + 12 hours);
        vm.warp(raisedAt + remaining - 1);
        (DataTypes.ThetaOutcome early,) = keeper.enforceTermination(id);
        assertEq(uint256(early), uint256(DataTypes.ThetaOutcome.Curing), "one second short of the resumed time");

        vm.warp(raisedAt + remaining);
        (DataTypes.ThetaOutcome due,) = keeper.enforceTermination(id);
        assertEq(uint256(due), uint256(DataTypes.ThetaOutcome.Closed), "due once the saved time and the stretch add up");
    }

    /// @notice Each change brings the clock up to now at the old floor and again at the new one, which is two
    /// reads of the pool. A change that skipped the first would read it once
    function test_setThetaMin_readsThePoolAtTheOldAndTheNewFloor() public {
        ssAMMHook h = ssAMMHook(address(meta.currency(id).ssammKey.hooks));
        vm.expectCall(address(h), abi.encodeCall(ssAMMHook.invariantD, ()), 2);
        meta.setThetaMin(id, 0.2e18);
    }

    /// @notice A fresh currency reads theta 1, which is over every floor the band admits, so even the highest
    /// floor opens no breach
    function test_setThetaMin_theHighestFloorLeavesAFreshCurrencySound() public {
        meta.setThetaMin(id, THETA_MIN_CEILING);
        assertEq(meta.thetaBreachedAtOf(id), 0, "a sound currency stays sound at the highest floor");
        assertEq(meta.theta(id), 1e18);
        assertFalse(meta.terminationPending());
    }
}
