// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernanceHarness} from "./VifiGovernanceHarness.sol";

// The governance scene's harness with two more selector views, by the binder's own expression: the fixed core's OTC
// door prices, which take the Allocator's fifth slot where the deprecated premium limit stood, and the theta floor's
// setter, the Curator's fifth slot. Nothing else.
contract VifiGovernanceOtcPricesHarness is VifiGovernanceHarness {
    constructor(Appointment memory a, Delays memory d, uint32 executionWindow_)
        VifiGovernanceHarness(a, d, executionWindow_)
    {}

    function selMvSetOtcPrices() external pure returns (bytes4) {
        return MetaVifi.setOtcPrices.selector;
    }

    function selMvSetThetaMin() external pure returns (bytes4) {
        return MetaVifi.setThetaMin.selector;
    }
}
