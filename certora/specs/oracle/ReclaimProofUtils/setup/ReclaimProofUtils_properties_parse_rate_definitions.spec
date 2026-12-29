methods {
    // SCOPE: texts of at most loop_iter bytes; parseRate's loop runs once for each byte of the text
    function parseRateHead(string) external returns (uint256, uint256, uint8, uint8, uint8) envfree;
    function byteAt(string, uint256) external returns (uint256, uint8) envfree;
}

// An ASCII decimal digit, the bytes parseRate reads as digits.
definition IS_DIGIT_RP(uint8 c) returns bool = c >= 48 && c <= 57;
