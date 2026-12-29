// Entry file for the stretch rule and its reach over the slice's start. Own file: that premise.

import "MetaVifi_theta_clock_slice.spec";
import "../setup/termination/MetaVifi_theta_clock_slice_admitted_start_definitions.spec";

// The clock a step starts from, held to the slice's start, so a witness does not start from a saved total the
// fixed clock never holds.
override function setupThetaClockStepStart(uint256 grace) {
    requireThetaClockStartAsHeld(grace);
}

// NOTE: The rules as written, over the start above.
use rule hlMvAStepIntoAStretchBelowIsNeverDue;
use rule rcMvAStepIntoAStretchBelowCanCarryBreachTime;
