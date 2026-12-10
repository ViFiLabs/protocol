// ReclaimProofUtils, OracleZk's proof readers and rate parser: free per call within their code (rates 1 to 2^128 - 1).

methods {
    // UNSAFE: a free verdict per call, true or false, on any prefix: the URL rules of the library are not modelled
    function ReclaimProofUtils.validUrlPrefix(string memory prefix) internal returns (bool)
        => validUrlPrefixParserCVL();

    // UNSAFE: a free verdict per call, true or false, on any value and prefix: the byte comparison is not modelled
    function ReclaimProofUtils.startsWith(string memory value, string memory prefix) internal returns (bool)
        => startsWithParserCVL();

    // UNSAFE: any string per call, or a free refusal (MalformedJson); the reading of the JSON is not modelled
    function ReclaimProofUtils.extractTopLevelStringField(string memory data, string memory fieldName) internal
        returns (string memory) => extractTopLevelFieldParserCVL();

    // UNSAFE: any string per call, or a free refusal (MalformedJson); the reading of the JSON is not modelled
    function ReclaimProofUtils.extractNestedStringField(string memory data, string memory objectName,
        string memory fieldName) internal returns (string memory) => extractNestedFieldParserCVL();

    // UNSAFE: any rate in the library's range, or a free refusal (MalformedRate); the decimal reading is not modelled
    function ReclaimProofUtils.parseRate(string memory text) internal returns (uint256) => parseRateParserCVL();
}

// Recorders: how many times each summary answered, and its last answer

persistent ghost mathint ghostOzParserValidUrlPrefixCount;
persistent ghost bool ghostOzParserValidUrlPrefixLast;

persistent ghost mathint ghostOzParserStartsWithCount;
persistent ghost bool ghostOzParserStartsWithLast;

persistent ghost mathint ghostOzParserTopLevelFieldCount;
persistent ghost bool ghostOzParserTopLevelFieldEmptyLast;

persistent ghost mathint ghostOzParserNestedFieldCount;
persistent ghost bool ghostOzParserNestedFieldEmptyLast;

persistent ghost mathint ghostOzParserParseRateCount;
persistent ghost uint256 ghostOzParserParseRateLast;

// Refusals each reader or the parser raised
persistent ghost mathint ghostOzParserRefusals;

function validUrlPrefixParserCVL() returns bool {
    bool answer;
    ghostOzParserValidUrlPrefixCount = ghostOzParserValidUrlPrefixCount + 1;
    ghostOzParserValidUrlPrefixLast = answer;
    return answer;
}

function startsWithParserCVL() returns bool {
    bool answer;
    ghostOzParserStartsWithCount = ghostOzParserStartsWithCount + 1;
    ghostOzParserStartsWithLast = answer;
    return answer;
}

// A top level string member, empty when missing or not a string, or a refusal of malformed JSON
function extractTopLevelFieldParserCVL() returns string {
    bool malformed;
    string field;
    ghostOzParserTopLevelFieldCount = ghostOzParserTopLevelFieldCount + 1;
    if (malformed) {
        ghostOzParserRefusals = ghostOzParserRefusals + 1;
        revert("ReclaimProofUtils__MalformedJson");
    }
    ghostOzParserTopLevelFieldEmptyLast = field.length == 0;
    return field;
}

// A string member of a top level object member, empty when either is missing, or a refusal of malformed JSON
function extractNestedFieldParserCVL() returns string {
    bool malformed;
    string field;
    ghostOzParserNestedFieldCount = ghostOzParserNestedFieldCount + 1;
    if (malformed) {
        ghostOzParserRefusals = ghostOzParserRefusals + 1;
        revert("ReclaimProofUtils__MalformedJson");
    }
    ghostOzParserNestedFieldEmptyLast = field.length == 0;
    return field;
}

// The rate in WAD, or a refusal of a malformed text
function parseRateParserCVL() returns uint256 {
    bool malformed;
    uint256 rate;
    ghostOzParserParseRateCount = ghostOzParserParseRateCount + 1;
    if (malformed) {
        ghostOzParserRefusals = ghostOzParserRefusals + 1;
        revert("ReclaimProofUtils__MalformedRate");
    }
    require(rate != 0 && to_mathint(rate) <= max_uint128,
        "SCOPE: every rate the parser returns is nonzero and fits 128 bits; a text out of range is refused above");
    ghostOzParserParseRateLast = rate;
    return rate;
}
