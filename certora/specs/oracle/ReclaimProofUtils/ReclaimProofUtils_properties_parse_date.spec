// The source date reader returns a day's 00:00 UTC from 1970 to 9999 for any text it accepts. Own file: by topic only.

import "setup/ReclaimProofUtils_properties_parse_date_definitions.spec";

// The rule takes its text as a request's string field, a shape the Prover reads exactly, as the parse rate file does;
// the field carries a date text here, not a URL.

// --- high_level ---

// RP-HL-22: an accepted source date reads as 00:00 UTC of a day from 1970 to 9999.
// NOTE: In either date format.
// NOTE: The soundness of the date model in OracleZk_date_parser.spec, which the dated publication rules take.
// UNSAFE: for dates in 1970 this rests on a calculation by hand
rule hlRpParseDateReturnsAMidnightFrom1970To9999(DataTypes.RateProofRequestParams request) {
    uint256 date = parseDate(request.trustedUrlPrefix, request.dateFormat);

    assert(to_mathint(date) % RP_SECONDS_PER_DAY_CVL() == 0 && to_mathint(date) <= RP_DATE_MAX_CVL(),
        "a date the reader accepts is a day's 00:00 UTC from 1970 to 9999");
}
