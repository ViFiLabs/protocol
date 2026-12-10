// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TerminationLib} from "src/lib/TerminationLib.sol";
import {AirlockLibDepthCapacityHubHarness} from "./AirlockLibDepthCapacityHubHarness.sol";

// The depth slice's capacity hub harness plus the core's theta read on the same free storage, so a rule can read the
// termination gate's theta arm over the real library. A subclass, so the slice's own scenes gain no door.
contract TerminationLibThetaDepthHarness is AirlockLibDepthCapacityHubHarness {
    // FINALHEAD: the client's theta (c79c3891) reads the ssAMM invariant against a genesis D, not the pool manager; a
    // free map of its own here so the harness compiles. What the rules read of it is to be restated.
    mapping(bytes32 => uint256) internal genesisDOf;

    // TerminationLib.theta is external, so it runs by delegatecall on this contract's storage.
    function theta(bytes32 id) external view returns (uint256) {
        return TerminationLib.theta(currencies, genesisDOf, id);
    }
}
