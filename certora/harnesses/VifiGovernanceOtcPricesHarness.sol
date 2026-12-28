// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernanceHarness} from "./VifiGovernanceHarness.sol";

// The governance scene's harness with five more selector views, by the binder's own expression: the fixed core's OTC
// door prices, which take the Allocator's fifth slot where the deprecated premium limit stood, the theta floor's
// setter, the Curator's fifth slot, and the Curator's sixth to eighth slots: the forced delisting, the recovery of a
// retired venue and the fee split. Nothing else.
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

    function selMvForceDelistAdapter() external pure returns (bytes4) {
        return MetaVifi.forceDelistAdapter.selector;
    }

    function selMvRecoverRetiredVenue() external pure returns (bytes4) {
        return MetaVifi.recoverRetiredVenue.selector;
    }

    function selMvSetAlphaBps() external pure returns (bytes4) {
        return MetaVifi.setAlphaBps.selector;
    }
}
