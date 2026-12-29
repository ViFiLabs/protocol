methods {
    // SCOPE: every rule holds for prefixes of at most 32 bytes; loop_iter 24 bounds the check's byte loop from byte 8
    function validUrlPrefix(string) external returns (bool) envfree;
    function checkWithBytes(string, uint256) external returns (bool, uint256, uint64, uint8) envfree;
}
