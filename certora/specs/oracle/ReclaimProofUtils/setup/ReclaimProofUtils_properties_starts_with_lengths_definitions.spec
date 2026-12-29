methods {
    // SCOPE: strings of at most loop_iter bytes; startsWith's byte loop runs once for each byte of the prefix
    function startsWithPlain(string, string) external returns (bool) envfree;
    function startsWithOwnHead(string, string, uint256) external returns (bool, uint256, uint256) envfree;
}
