// ReclaimProofUtils.parseDate, the reader of a proof's source date: free per call within its range. Every conf of both
// oracle scenes takes it, through OracleZk_base.spec: with the reader's real code the prover loses track of memory in
// _slice and answers publishRate's calls to the gate and the verifier with arbitrary values.

methods {
    // UNSAFE: any 00:00 UTC of a day from 1970 to 9999 per call, or a free refusal (MalformedDate); the reading of the
    // text is not modelled. RP-HL-22 proves on parseDate's real code that a parse which completes returns such a
    // midnight.
    function ReclaimProofUtils.parseDate(string memory text, DataTypes.SourceDateFormat format) internal
        returns (uint256) => parseDateParserCVL();
}

// SAFE: retyped from ReclaimProofUtils' year range (DATE_MIN_YEAR 1970 to 9999), no getter: 9999-12-31 at 00:00 UTC
definition OZ_PARSER_DATE_MAX_CVL() returns mathint = 253402214400;

// SAFE: retyped Solidity's `1 days`
definition OZ_SECONDS_PER_DAY_CVL() returns mathint = 86400;

// Recorders: how many times the date reader answered, whether its last call refused, and its last date
persistent ghost mathint ghostOzParserParseDateCount;
persistent ghost bool ghostOzParserParseDateRefusedLast;
persistent ghost uint256 ghostOzParserParseDateLast;

// A source date's 00:00 UTC, or a refusal of a text that does not match the request's format
function parseDateParserCVL() returns uint256 {
    bool malformed;
    uint256 date;
    ghostOzParserParseDateCount = ghostOzParserParseDateCount + 1;
    ghostOzParserParseDateRefusedLast = malformed;
    if (malformed) {
        revert("ReclaimProofUtils__MalformedDate");
    }
    require(to_mathint(date) % OZ_SECONDS_PER_DAY_CVL() == 0 && to_mathint(date) <= OZ_PARSER_DATE_MAX_CVL(),
        "SCOPE: every date the reader returns is a day's 00:00 UTC from 1970 to 9999");
    ghostOzParserParseDateLast = date;
    return date;
}

// publishRate's date check (OracleZk._observedAt) passed in the call: its date parsed once since parsesBefore, is not
// after the claim's signing time and lies within the pinned request's source age.
function ozSourceDateAdmitted(env e, mathint parsesBefore, mathint publishedAt) returns bool {
    mathint observedAt = ghostOzParserParseDateLast;
    return ghostOzParserParseDateCount == parsesBefore + 1 && !ghostOzParserParseDateRefusedLast
        && observedAt <= publishedAt
        && to_mathint(e.block.timestamp) - observedAt <= ghostOzProofRequestMaxSourceAge64;
}

// publishRate's date check refused in the call: the date member read second is empty, or the date did not parse, is
// after the claim's signing time or is older than the pinned request's source age.
function ozSourceDateRefused(env e, mathint nestedReadsBefore, mathint parsesBefore, mathint publishedAt) returns bool {
    bool dateEmpty = ghostOzParserNestedFieldCount == nestedReadsBefore + 2 && ghostOzParserNestedFieldEmptyLast;
    bool dateRead = ghostOzParserParseDateCount == parsesBefore + 1;
    mathint observedAt = ghostOzParserParseDateLast;
    return dateEmpty || dateRead && (ghostOzParserParseDateRefusedLast || observedAt > publishedAt
        || to_mathint(e.block.timestamp) - observedAt > ghostOzProofRequestMaxSourceAge64);
}
