// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AycLib} from "src/lib/AycLib.sol";
import {WaterfallLibMarkOrderHarness} from "./WaterfallLibMarkOrderHarness.sol";

// The mark order harness plus the reads a rule needs to fix every book of one start. A subclass of its own, so the
// slices on WaterfallLibMarkOrderHarness do not move.
contract WaterfallLibMarkOrderPointHarness is WaterfallLibMarkOrderHarness {
    function maxAgeOf(address venue) external view returns (uint256) {
        return ayc.params[venue].maxAge;
    }

    function maxGainRateBpsOf(address venue) external view returns (uint256) {
        return ayc.params[venue].maxGainRateBps;
    }

    function maxGainBpsOf(address venue) external view returns (uint256) {
        return ayc.params[venue].maxGainBps;
    }

    function freezeWindowOf(address venue) external view returns (uint256) {
        return ayc.params[venue].freezeWindow;
    }

    function readGasOf(address venue) external view returns (uint256) {
        return ayc.params[venue].readGas;
    }

    function writeGasOf(address venue) external view returns (uint256) {
        return ayc.params[venue].writeGas;
    }

    function silentSinceOf(address venue) external view returns (uint256) {
        return ayc.silentSince[venue];
    }

    function isClosed(address venue) external view returns (bool) {
        return ayc.closed[venue];
    }

    function roundingReserveOf() external view returns (uint256) {
        return ayc.roundingReserve;
    }

    // When a venue was last marked, from the library's own storage: its listing, its first deposit or its last mark.
    function markedAtOf(address venue) external view returns (uint256) {
        return AycLib.aycStore().markedAt[venue];
    }
}
