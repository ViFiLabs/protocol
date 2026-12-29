methods {
    // SAFE: the gate's rate view, a never reverting getter; the rule sets the rate each read returns
    function _.rate(bytes32) external => ghostVkWitnessRate256 expect uint256 ALL;
}

// The rate the gate answers the witness's rate read with; the rule writes it before each read.
persistent ghost uint256 ghostVkWitnessRate256;
