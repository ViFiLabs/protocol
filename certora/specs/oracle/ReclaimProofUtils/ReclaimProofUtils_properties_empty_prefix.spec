// startsWith and the URL check both refuse an empty prefix, without reverting. Own file: its own definitions.

import "setup/ReclaimProofUtils_properties_empty_prefix_definitions.spec";

// The empty prefix is built in the helper, not passed in, so each rule here meets its case on every run.

// --- high_level ---

// RP-HL-12: startsWith refuses an empty prefix, without reverting.
rule hlRpStartsWithRefusesAnEmptyPrefix(string value) {
    bool answer = startsWithEmpty@withrevert(value);
    bool reverted = lastReverted;

    assert(!reverted && !answer, "an empty prefix is refused without a revert");
}

// RP-HL-18: the check refuses an empty prefix, without reverting.
rule hlRpValidUrlPrefixRefusesAnEmptyPrefix() {
    bool admitted = validUrlPrefixEmpty@withrevert();
    bool reverted = lastReverted;

    assert(!reverted && !admitted, "an empty prefix is refused without a revert");
}
