// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {OracleFixture} from "test/utils/OracleFixture.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {IOracleZk} from "src/interfaces/IOracleZk.sol";
import {MAX_CURATOR_DELAY} from "src/interfaces/core/IAYCRegistry.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The anchor reset under two distinct signers: a Curator that resets and a Guardian that approves,
/// both bound through VifiGovernance's AccessManager the way the deploy binds them.
contract OracleResetApprovalTest is OracleFixture {
    bytes32 internal constant OTHER = keccak256("NGN");

    VifiGovernance internal vifiGovernance;
    address internal curator;
    address internal guardian;
    uint64 internal lapse;
    uint256 internal step;

    function setUp() public {
        curator = makeAddr("curator");
        guardian = makeAddr("guardian");
        VifiGovernance.Appointment memory appointment = VifiGovernance.Appointment({
            admin: address(this), owner: address(this), curator: curator, allocator: address(this), guardian: guardian
        });
        vifiGovernance = new VifiGovernance(appointment, VifiGovernance.Delays({curator: 0, grant: 0}), 7 days);
        deployOracleUnder(vifiGovernance);
        gate.registerCurrency(OTHER, genesisRate, guard);

        bytes4[] memory curated = new bytes4[](1);
        curated[0] = IOracleGate.resetAnchor.selector;
        vifiGovernance.setTargetFunctionRole(address(gate), curated, vifiGovernance.CURATOR_ROLE());
        bytes4[] memory guarded = new bytes4[](1);
        guarded[0] = IOracleGate.approveAnchorReset.selector;
        vifiGovernance.setTargetFunctionRole(address(gate), guarded, vifiGovernance.GUARDIAN_ROLE());

        lapse = gate.RESET_APPROVAL_LAPSE();
        step = at(13_000);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Approval and reset                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_lapse_isSevenDaysAndOutlastsTheLongestCuratorDelay() public view {
        assertEq(lapse, 7 days);
        assertGt(
            lapse, MAX_CURATOR_DELAY, "an approval given at scheduling still stands after the longest Curator delay"
        );
    }

    function test_approveAnchorReset_storesTheRangeAndEmits() public {
        uint64 now_ = uint64(vm.getBlockTimestamp());
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.AnchorResetApproved(CCY, step - 1, step + 1, now_ + lapse);
        _approve(step - 1, step + 1);

        DataTypes.OracleResetApproval memory approval = gate.resetApproval(CCY);
        assertEq(approval.minPrint, step - 1);
        assertEq(approval.maxPrint, step + 1);
        assertEq(approval.approvedAt, now_);
        assertEq(gate.resetApproval(OTHER).approvedAt, 0, "the approval belongs to one currency");
    }

    function test_resetAnchor_succeedsWithTheGuardiansApprovalAndUsesItUp() public {
        uint64 publishedAt = _store(step);
        _approve(step - 1, step + 1);

        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.AnchorReset(CCY, step, publishedAt);
        _reset(step - 1, step + 1);

        DataTypes.OracleGateState memory state = gate.currencyState(CCY);
        assertEq(state.pendingRate, step);
        assertEq(state.pendingPublishedAt, publishedAt);
        assertTrue(state.pendingReset);
        assertEq(state.moveAccumBps, guard.moveBudgetBps, "the reset still holds the window's whole budget");
        assertEq(gate.resetApproval(CCY).approvedAt, 0, "the approval is used up");
        assertEq(gate.resetApproval(CCY).minPrint, 0);
        assertEq(gate.resetApproval(CCY).maxPrint, 0);
        assertEq(gate.rate(CCY), genesisRate, "the reset waits its activation delay");
        vm.warp(vm.getBlockTimestamp() + gate.ACTIVATION_DELAY());
        assertEq(gate.rate(CCY), step);
    }

    /// @dev A later approval of the currency replaces the earlier one and restarts its lapse, so approving
    /// another range withdraws the first.
    function test_approveAnchorReset_aNewApprovalReplacesTheOldOne() public {
        _store(step);
        _approve(step, step);
        vm.warp(vm.getBlockTimestamp() + lapse - 1);
        _approve(step - 5, step + 5);
        DataTypes.OracleResetApproval memory approval = gate.resetApproval(CCY);
        assertEq(approval.minPrint, step - 5);
        assertEq(approval.maxPrint, step + 5);
        assertEq(approval.approvedAt, vm.getBlockTimestamp());

        _resetReverting(
            abi.encodeWithSelector(Errors.OracleGate__ResetApprovalRangeMismatch.selector, CCY, step - 5, step + 5),
            step,
            step
        );
        // The first approval's lapse has passed, the second's has not. The print must be fresh again.
        vm.warp(vm.getBlockTimestamp() + 1);
        _store(step);
        _reset(step - 5, step + 5);
        assertEq(gate.currencyState(CCY).pendingRate, step);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Refusals                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_resetAnchor_refusesTheCuratorAlone() public {
        _store(step);
        _resetReverting(abi.encodeWithSelector(Errors.OracleGate__ResetNotApproved.selector, CCY), step, step);
        assertEq(gate.currencyState(CCY).pendingRate, 0, "no rate moved");
        assertFalse(gate.isPending(CCY));
    }

    function test_resetAnchor_refusesTheGuardianAlone() public {
        _store(step);
        _approve(step, step);
        bytes memory refusal =
            abi.encodeWithSelector(Errors.Oracle__NotAuthorized.selector, guardian, IOracleGate.resetAnchor.selector);
        vm.prank(guardian);
        vm.expectRevert(refusal);
        gate.resetAnchor(CCY, step, step);
        assertEq(gate.currencyState(CCY).pendingRate, 0, "no rate moved");
        assertEq(gate.resetApproval(CCY).approvedAt, vm.getBlockTimestamp(), "the approval still stands");
    }

    function test_approveAnchorReset_refusesTheCuratorAndAnyoneElse() public {
        address[3] memory callers = [curator, address(0xBEEF), address(this)];
        for (uint256 i = 0; i < callers.length; i++) {
            vm.prank(callers[i]);
            vm.expectRevert(
                abi.encodeWithSelector(
                    Errors.Oracle__NotAuthorized.selector, callers[i], IOracleGate.approveAnchorReset.selector
                )
            );
            gate.approveAnchorReset(CCY, step, step);
        }
        assertEq(gate.resetApproval(CCY).approvedAt, 0);
    }

    function test_approveAnchorReset_refusesAnUnregisteredCurrencyAndAnInvertedRange() public {
        bytes32 unknown = keccak256("XXX");
        vm.prank(guardian);
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleGate__CurrencyNotRegistered.selector, unknown));
        gate.approveAnchorReset(unknown, step, step);

        vm.prank(guardian);
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleGate__ApprovalRangeInverted.selector, step + 1, step));
        gate.approveAnchorReset(CCY, step + 1, step);

        _approve(step, step);
        assertEq(
            gate.resetApproval(CCY).approvedAt, vm.getBlockTimestamp(), "an equal minimum and maximum is one price"
        );
    }

    function test_resetAnchor_refusesAnApprovalOfAnotherCurrency() public {
        _store(step);
        vm.prank(guardian);
        gate.approveAnchorReset(OTHER, step, step);
        _resetReverting(abi.encodeWithSelector(Errors.OracleGate__ResetNotApproved.selector, CCY), step, step);
        assertEq(gate.resetApproval(OTHER).approvedAt, vm.getBlockTimestamp(), "the other currency's approval stands");
    }

    function test_resetAnchor_refusesAnotherRange() public {
        _store(step);
        _approve(step - 10, step + 10);
        bytes memory refusal =
            abi.encodeWithSelector(Errors.OracleGate__ResetApprovalRangeMismatch.selector, CCY, step - 10, step + 10);
        // Narrower, wider, shifted either way, and an exact bound moved by one wei at either end.
        uint256[2][6] memory wrong = [
            [step - 9, step + 10],
            [step - 10, step + 9],
            [step - 11, step + 10],
            [step - 10, step + 11],
            [step, step],
            [uint256(0), type(uint256).max]
        ];
        for (uint256 i = 0; i < wrong.length; i++) {
            _resetReverting(refusal, wrong[i][0], wrong[i][1]);
        }
        assertEq(gate.resetApproval(CCY).approvedAt, vm.getBlockTimestamp(), "a refused reset keeps the approval");
        _reset(step - 10, step + 10);
        assertEq(gate.currencyState(CCY).pendingRate, step);
    }

    /// @dev An approval holds for RESET_APPROVAL_LAPSE: valid one second before, refused from the lapse on.
    function test_resetAnchor_refusesAnExpiredApproval() public {
        uint64 approvedAt = uint64(vm.getBlockTimestamp());
        _approve(step, step);
        uint256 snapshot = vm.snapshotState();

        vm.warp(approvedAt + lapse - 1);
        _store(step);
        _reset(step, step);
        assertEq(gate.currencyState(CCY).pendingRate, step, "one second before the lapse it still works");

        vm.revertToState(snapshot);
        vm.warp(approvedAt + lapse);
        _store(step);
        _resetReverting(
            abi.encodeWithSelector(Errors.OracleGate__ResetApprovalExpired.selector, CCY, approvedAt), step, step
        );
        assertEq(gate.currencyState(CCY).pendingRate, 0, "no rate moved");

        // A fresh approval revives the path.
        _approve(step, step);
        _reset(step, step);
        assertEq(gate.currencyState(CCY).pendingRate, step);
    }

    function test_resetAnchor_refusesAReplayedApproval() public {
        _store(step);
        _approve(step, step);
        _reset(step, step);

        // A second step beyond the band of the served rate, newer than the pending reset, same range.
        vm.warp(vm.getBlockTimestamp() + 1);
        _store(step);
        _resetReverting(abi.encodeWithSelector(Errors.OracleGate__ResetNotApproved.selector, CCY), step, step);

        // The same reset again needs its own approval.
        _approve(step, step);
        _reset(step, step);
        assertEq(gate.resetApproval(CCY).approvedAt, 0);
    }

    function test_resetAnchor_refusesAPrintInBandAndKeepsTheApproval() public {
        // The stored print is 5% above the live rate, inside the band; a mock keeps the gate from accepting it.
        uint256 inBand = at(10_500);
        vm.mockCall(
            address(oracle),
            abi.encodeCall(IOracleZk.latestPrint, (CCY)),
            abi.encode(inBand, uint64(vm.getBlockTimestamp()))
        );
        _approve(0, type(uint256).max);
        _resetReverting(
            abi.encodeWithSelector(Errors.OracleGate__ResetPrintInBand.selector, inBand, genesisRate),
            0,
            type(uint256).max
        );
        assertEq(gate.resetApproval(CCY).approvedAt, vm.getBlockTimestamp(), "the approval stands");
        assertEq(gate.currencyState(CCY).pendingRate, 0);
    }

    /// @dev The approval does not widen what the reset checks. A print outside the approved range, older
    /// than tauO or missing is refused whatever the Guardian approved.
    function test_resetAnchor_keepsEveryOtherCheckUnderAnApproval() public {
        uint64 t = _store(step);
        _approve(0, step - 1);
        _resetReverting(
            abi.encodeWithSelector(Errors.OracleGate__ResetPrintOutOfRange.selector, step, 0, step - 1), 0, step - 1
        );

        _approve(0, type(uint256).max);
        vm.warp(t + guard.tauO + 1);
        _resetReverting(abi.encodeWithSelector(Errors.OracleGate__ResetPrintStale.selector, t), 0, type(uint256).max);

        vm.mockCall(address(oracle), abi.encodeCall(IOracleZk.latestPrint, (CCY)), abi.encode(uint256(0), uint64(0)));
        _resetReverting(abi.encodeWithSelector(Errors.OracleGate__ResetNoPrint.selector, CCY), 0, type(uint256).max);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            Fuzz                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Over every print beyond the band, every approved range around it and every age of the approval:
    /// the reset goes through exactly when the approval has not lapsed and the call names its exact range.
    function test_fuzz_resetAnchor_needsAFreshApprovalOfTheExactRange(
        uint256 stepSeed,
        bool rises,
        uint256 belowSeed,
        uint256 aboveSeed,
        uint256 ageSeed,
        uint8 variant
    ) public {
        uint256 stepBps = bound(stepSeed, guard.bandBps + 1, rises ? 90_000 : 9_000);
        uint256 printRate = rises ? at(10_000 + stepBps) : at(10_000 - stepBps);
        uint256 minPrint = printRate - bound(belowSeed, 0, printRate);
        uint256 maxPrint = printRate + bound(aboveSeed, 0, gate.RATE_CEILING());
        uint256 age = bound(ageSeed, 0, 2 * uint256(lapse));

        uint64 approvedAt = uint64(vm.getBlockTimestamp());
        _approve(minPrint, maxPrint);
        vm.warp(approvedAt + age);
        _store(printRate);

        // Variant 0 names the approved range; 1 moves the maximum by one wei; 2 moves the minimum by one wei.
        uint256 calledMin = variant % 3 == 2 ? minPrint + 1 : minPrint;
        uint256 calledMax = variant % 3 == 1 ? maxPrint + 1 : maxPrint;
        if (age >= lapse) {
            _resetReverting(
                abi.encodeWithSelector(Errors.OracleGate__ResetApprovalExpired.selector, CCY, approvedAt),
                calledMin,
                calledMax
            );
        } else if (variant % 3 != 0) {
            _resetReverting(
                abi.encodeWithSelector(Errors.OracleGate__ResetApprovalRangeMismatch.selector, CCY, minPrint, maxPrint),
                calledMin,
                calledMax
            );
        } else {
            _reset(calledMin, calledMax);
            assertEq(gate.currencyState(CCY).pendingRate, printRate, "the reset adopted the proven print");
            assertEq(gate.resetApproval(CCY).approvedAt, 0, "the approval is used up");
            _resetReverting(
                abi.encodeWithSelector(Errors.OracleGate__ResetNotApproved.selector, CCY), calledMin, calledMax
            );
        }
    }

    /// @dev An approval never makes a print inside the band adoptable, and the refusal leaves it standing.
    function test_fuzz_resetAnchor_refusesAPrintInBandUnderAnApproval(uint256 deviationSeed, bool rises) public {
        uint256 band = Math.mulDiv(genesisRate, guard.bandBps, 10_000);
        uint256 deviation = bound(deviationSeed, 0, band);
        uint256 printRate = rises ? genesisRate + deviation : genesisRate - deviation;
        vm.mockCall(
            address(oracle),
            abi.encodeCall(IOracleZk.latestPrint, (CCY)),
            abi.encode(printRate, uint64(vm.getBlockTimestamp()))
        );
        _approve(printRate, printRate);
        _resetReverting(
            abi.encodeWithSelector(Errors.OracleGate__ResetPrintInBand.selector, printRate, genesisRate),
            printRate,
            printRate
        );
        assertEq(gate.resetApproval(CCY).approvedAt, vm.getBlockTimestamp());
        assertEq(gate.rate(CCY), genesisRate);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _approve(uint256 minPrint, uint256 maxPrint) internal {
        vm.prank(guardian);
        gate.approveAnchorReset(CCY, minPrint, maxPrint);
    }

    function _reset(uint256 minPrint, uint256 maxPrint) internal {
        vm.prank(curator);
        gate.resetAnchor(CCY, minPrint, maxPrint);
    }

    function _resetReverting(bytes memory refusal, uint256 minPrint, uint256 maxPrint) internal {
        vm.prank(curator);
        vm.expectRevert(refusal);
        gate.resetAnchor(CCY, minPrint, maxPrint);
    }

    /// @dev Publishes a step the band refuses at now, so the gate stores it without accepting it.
    function _store(uint256 rate) internal returns (uint64 publishedAt) {
        publishedAt = uint64(vm.getBlockTimestamp());
        assertFalse(publish(CCY, rate, publishedAt), "the band refuses the step");
        (uint256 stored, uint64 storedAt) = oracle.latestPrint(CCY);
        assertEq(stored, rate);
        assertEq(storedAt, publishedAt);
    }
}
