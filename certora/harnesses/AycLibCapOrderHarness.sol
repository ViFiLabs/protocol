// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AycLib} from "src/lib/AycLib.sol";
import {AycLibCapHarness} from "./AycLibCapHarness.sol";

// The cap slice's harness plus two doors, the raise's watermark step and a swap of the first two listed venues, so a
// rule can run one step in both listing orders from one state. A subclass of its own, so the cap slice does not move.
contract AycLibCapOrderHarness is AycLibCapHarness {
    // AycLib.lowerWatermarksForRaise is external, so it runs by delegatecall on this contract's storage.
    function lowerWatermarksForRaise(uint256 realized) external {
        AycLib.lowerWatermarksForRaise(ayc, aycMarked, realized);
    }

    // Swaps the first two entries of the venue list and writes nothing else; reverts on a list of fewer than two.
    function swapFirstTwoVenues() external {
        address first = ayc.venues[0];
        ayc.venues[0] = ayc.venues[1];
        ayc.venues[1] = first;
    }
}
