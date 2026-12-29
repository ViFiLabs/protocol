// The contract alias and entry of the spec on another currency's prefix words, which imports this file.

using OracleZkPrefixWordReader as _OracleZkPrefixWordReader;

methods {
    function _OracleZkPrefixWordReader.storedPrefixLengthAndWordAt(bytes32, uint256) external
        returns (uint256, bytes32) envfree;
}
