// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {AycLib} from "src/lib/AycLib.sol";
import {AYC_KEEP_GAS_CAP} from "src/interfaces/core/IAYCRegistry.sol";

// AycLib's cap step and venue read on a scene of their own (MV-RV-129, MV-HL-181). The registry and the watermarks are
// this contract's storage, left free, and usdc() answers a free token, the slice's model of the core's USDC.
contract AycLibCapHarness {
    DataTypes.AycRegistry internal ayc;
    mapping(address => uint256) internal aycMarked;
    address internal usdcToken;

    // AycLib.stepAdapterCap is external, so it runs by delegatecall on this contract's storage. Both gas caps are
    // kept (AYC_KEEP_GAS_CAP), so the step moves the exposure cap alone, the step this scene's rules state.
    function stepAdapterCap(address venue, uint256 newCap) external {
        AycLib.stepAdapterCap(ayc, aycMarked, venue, newCap, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
    }

    // The core's usdc(), which AycLib reads through MetaVifi(address(this)).usdc() in AycLib._usdc.
    function usdc() external view returns (address) {
        return usdcToken;
    }

    // The AUM the cap step compares a raise with, AycLib._aum's line, which AycLib keeps private: the core's USDC
    // read from this contract's token, plus _valueOf. A script checks it against AycLib's own.
    function aumOf() external view returns (uint256) {
        return IERC20(usdcToken).balanceOf(address(this)) + _valueOf();
    }

    // AycLib._value's body over this contract's registry and watermarks.
    function _valueOf() internal view returns (uint256 total) {
        uint256 n = ayc.venues.length;
        for (uint256 i = 0; i < n; i++) {
            address venue = ayc.venues[i];
            (uint256 live,) = AycLib.read(ayc, aycMarked, venue);
            total += live;
        }
    }

    // A venue's read as the mark takes it, AycLib.readState unchanged.
    function readStateOf(address venue)
        external
        view
        returns (uint256 venueValue, DataTypes.VenueState state, uint256 updatedAt)
    {
        return AycLib.readState(ayc, aycMarked, venue);
    }

    // Reads of the registry and the watermarks, with no arithmetic.
    function exposureCapOf(address venue) external view returns (uint256) {
        return ayc.params[venue].exposureCap;
    }

    function markedOf(address venue) external view returns (uint256) {
        return aycMarked[venue];
    }

    function rampStepBps() external view returns (uint256) {
        return ayc.ramp.stepBps;
    }

    function rampCeilingBps() external view returns (uint256) {
        return ayc.ramp.ceilingBps;
    }

    function venueCount() external view returns (uint256) {
        return ayc.venues.length;
    }

    function venueAt(uint256 i) external view returns (address) {
        return ayc.venues[i];
    }

    function usdcTokenOf() external view returns (address) {
        return usdcToken;
    }
}
