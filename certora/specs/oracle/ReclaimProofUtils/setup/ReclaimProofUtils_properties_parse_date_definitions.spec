methods {
    // SCOPE: texts the reader accepts run its loops at most twelve times (a month name of at most nine bytes, at most
    // eleven earlier months); an ISO date reads its first ten bytes
    function parseDate(string, DataTypes.SourceDateFormat) external returns (uint256) envfree;
}

// SAFE: retyped from ReclaimProofUtils' year range (DATE_MIN_YEAR 1970 to 9999), no getter: 9999-12-31 at 00:00 UTC
definition RP_DATE_MAX_CVL() returns mathint = 253402214400;

// SAFE: retyped Solidity's `1 days`
definition RP_SECONDS_PER_DAY_CVL() returns mathint = 86400;
