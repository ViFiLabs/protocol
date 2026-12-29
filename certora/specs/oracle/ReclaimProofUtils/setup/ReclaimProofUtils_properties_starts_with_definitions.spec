methods {
    // SCOPE: strings of at most loop_iter bytes; startsWith's byte loop runs once for each byte of the prefix
    function startsWithBytes(string, string, uint256) external returns (bool, uint256, uint256, uint8, uint8) envfree;
}
