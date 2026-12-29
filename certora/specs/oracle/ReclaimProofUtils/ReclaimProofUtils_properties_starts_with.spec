// startsWith refuses a value differing below both lengths, and accepts a nonempty value against itself. Own file: its own definitions.

import "setup/ReclaimProofUtils_properties_starts_with_definitions.spec";

// A rule that reads a text's bytes takes it as a request's string field, a shape the Prover reads exactly; a rule
// that reads lengths alone takes plain strings.

// --- high_level ---

// RP-HL-13: startsWith refuses a value that differs from the prefix at a byte below both lengths.
rule hlRpStartsWithRefusesADifferingByte(DataTypes.RateProofRequestParams value,
    DataTypes.RateProofRequestParams prefix, uint256 j)
{
    bool answer; uint256 valueLen; uint256 prefixLen; uint8 valueAtJ; uint8 prefixAtJ;
    answer, valueLen, prefixLen, valueAtJ, prefixAtJ = startsWithBytes(value.trustedUrlPrefix,
        prefix.trustedUrlPrefix, j);

    assert(j < prefixLen && j < valueLen && valueAtJ != prefixAtJ => !answer,
        "a byte below the prefix's length that differs from the value's refuses the value");
}

// RP-HL-14: startsWith accepts a value that is not empty against itself as the prefix.
rule hlRpStartsWithAcceptsAValueAsItsOwnPrefix(string value) {
    bool answer; uint256 valueLen; uint256 prefixLen; uint8 valueAtJ; uint8 prefixAtJ;
    answer, valueLen, prefixLen, valueAtJ, prefixAtJ = startsWithBytes(value, value, 0);

    assert(valueLen > 0 => answer, "a value that is not empty starts with itself");
}
