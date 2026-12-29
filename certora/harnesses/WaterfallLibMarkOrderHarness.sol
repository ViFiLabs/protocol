// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {WaterfallLibMarkHarness} from "./WaterfallLibMarkHarness.sol";

// The mark harness plus one door that swaps the first two listed venues, so a rule can run one mark in both listing
// orders from one state. A subclass of its own, so the slices on WaterfallLibMarkHarness do not move.
contract WaterfallLibMarkOrderHarness is WaterfallLibMarkHarness {
    // Swaps the first two entries of the venue list and writes nothing else; reverts on a list of fewer than two.
    function swapFirstTwoVenues() external {
        address first = ayc.venues[0];
        ayc.venues[0] = ayc.venues[1];
        ayc.venues[1] = first;
    }
}
