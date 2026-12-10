// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {AycLib} from "src/lib/AycLib.sol";

// AycLib.status on a scene of its own, over one free registry, so it runs as its real body; the storage it reads is
// this contract's, left free, and each function forwards its arguments unchanged.
contract AycStatusHarness {
    mapping(address => uint256) internal aycMarked;
    DataTypes.AycRegistry internal ayc;

    // AycLib.status is external; it runs by delegatecall on this contract's storage.
    function status() external view returns (uint256 total, address[] memory unreadable, uint256 frozenHeld) {
        return AycLib.status(ayc, aycMarked);
    }

    // AycLib.read is internal: the reading status takes for one venue, its value and whether it is trusted.
    function readOf(address venue) external view returns (uint256 venueValue, bool trusted) {
        return AycLib.read(ayc, aycMarked, venue);
    }

    // Reads of the storage status uses; no arithmetic.
    function venueCount() external view returns (uint256) {
        return ayc.venues.length;
    }

    // Zero past the end of the venue list, so a read of an empty slot never reverts.
    function venueAt(uint256 i) external view returns (address) {
        return i < ayc.venues.length ? ayc.venues[i] : address(0);
    }

    function freezeWindowOf(address venue) external view returns (uint256) {
        return ayc.params[venue].freezeWindow;
    }

    function silentSinceOf(address venue) external view returns (uint256) {
        return ayc.silentSince[venue];
    }
}
