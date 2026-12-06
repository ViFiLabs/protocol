// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {IRealizer} from "src/interfaces/core/IRealizer.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";
import {SilentVenueWriteDownBase, IKeeperWriteDown} from "test/SilentVenueWriteDown.t.sol";

/// @notice The Curator's doors for a silent venue run to completion under a global pause, next to the pause matrix.
/// The matrix shows that no pause gate stands in front of each door's first check. These tests run a successful
/// write-down, a forced delist and a recovery, so a gate anywhere deeper in the path, including in the raise that a
/// write-down can escalate into, fails them
contract AYCSilentVenuePauseTest is SilentVenueWriteDownBase {
    /// @dev A write-down one unit past the vault's claim spends every stage and escalates into the raise, which
    /// emits Realized. It lands under a global pause that still stands afterwards
    function test_pause_aWriteDownThatEscalatesIntoTheRaiseRunsUnderAGlobalPause() public {
        _fixtureWithEveryStageFunded();
        meta.pause(true, bytes32(0), 1 days);
        assertGt(meta.pausedUntil(), vm.getBlockTimestamp(), "not vacuous: the protocol is paused");
        Claim memory was = _claim();
        uint256 marked = meta.aycMarked(address(venue));
        uint256 claim = _vaultClaim(was);

        uint256 w = marked - claim - 1;
        vm.expectEmit(false, false, false, false, address(meta));
        emit IRealizer.Realized(0, 0, 0);
        IKeeperWriteDown(address(keeper)).writeDown(address(venue), w, EVIDENCE);

        Claim memory after_ = _claim();
        assertEq(after_.float + after_.hub + after_.fees + after_.purse, 0, "the stages were spent under the pause");
        assertEq(meta.aycMarked(address(venue)), w, "the watermark is w");
        assertEq(IKeeperWriteDown(address(meta)).writtenDown(address(venue)), claim + 1, "and the fall is recorded");
        assertGt(meta.pausedUntil(), vm.getBlockTimestamp(), "still paused after the call");
    }

    /// @dev A write-down to zero, the forced delist and the recovery all complete under a global pause, and the
    /// recovery lowers the written-off amount by what came back
    function test_pause_aForcedDelistAndARecoveryRunUnderAGlobalPause() public {
        _fillFloat(GENESIS_FLOAT);
        idA = _createCurrency("NGN", PROVISION);
        meta.deployIdle(address(venue), deployableIdleOf(meta));
        _silence();
        meta.pause(true, bytes32(0), 2 days);
        uint256 marked = meta.aycMarked(address(venue));
        _writeDownBy(marked);
        assertEq(meta.aycMarked(address(venue)), 0, "written down to zero under the pause");

        meta.forceDelistAdapter(address(venue));
        assertEq(meta.writtenOff(address(venue)), marked, "force-delisted under the pause");

        venue.script(IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Honest, 0);
        (uint256 redeemed, uint256 claimed) = meta.recoverRetiredVenue(address(venue));
        assertGt(redeemed, 0, "recovered under the pause");
        assertEq(claimed, redeemed < marked ? redeemed : marked, "claimed up to the written-off amount");
        assertEq(meta.writtenOff(address(venue)), marked - claimed);
        assertEq(meta.pendingGain(), claimed, "and waiting for the next mark");
        assertGt(meta.pausedUntil(), vm.getBlockTimestamp(), "still paused after the calls");
    }
}
