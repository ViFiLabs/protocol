// The contract alias and entries of the OracleZk prefix bytes spec, which imports this file.

using OracleZkPrefixReader as _OracleZkPrefixReader;

methods {
    function _OracleZkPrefixReader.storedPrefixWordAt(bytes32, uint256) external returns (bytes32) envfree;
    function _OracleZkPrefixReader.wordAt(string, uint256) external returns (bytes32) envfree;
}
