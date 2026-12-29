// startsWith accepts a longer value starting with the prefix, and refuses a shorter one without reverting. Own file: its own definitions.

import "setup/ReclaimProofUtils_properties_starts_with_lengths_definitions.spec";

// A rule on a value that carries the prefix passes the value twice, and the helper cuts the second copy into the
// prefix, so no text is built in CVL; a rule that reads lengths alone takes plain strings.

// --- high_level ---

// RP-HL-19: startsWith accepts a value longer than the prefix whose first bytes are the prefix.
rule hlRpStartsWithAcceptsALongerValueCarryingThePrefix(string value, uint256 cut) {
    bool answer; uint256 valueLen; uint256 prefixLen;
    answer, valueLen, prefixLen = startsWithOwnHead(value, value, cut);

    assert(prefixLen > 0 && prefixLen < valueLen => answer, "a longer value that carries the prefix starts with it");
}

// RP-HL-20: startsWith refuses a value shorter than the prefix, without reverting.
rule hlRpStartsWithRefusesAShorterValue(string value, string prefix) {
    bool answer = startsWithPlain@withrevert(value, prefix);
    bool reverted = lastReverted;

    assert(value.length < prefix.length => !reverted && !answer,
        "a value shorter than the prefix is refused without a revert");
}
