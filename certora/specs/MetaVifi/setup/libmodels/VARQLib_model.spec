// VARQLib answered at its call sites: mutators write nothing and return free values; reads no mirror.
// VARQLib.swapFForRExactOut has no caller and no entry.

methods {
    // VARQLib, mutating.
    // UNSAFE: the issuance and buy back legs write nothing and drop every refusal
    function VARQLib.swapRForF(address, DataTypes.Currency storage, uint256) external returns (uint256) => NONDET;
    function VARQLib.collect(address, bytes32, uint256, bytes) external => NONDET;
    function VARQLib.forward(mapping(bytes32 => DataTypes.OtcState) storage, mapping(bytes32 => uint256) storage,
        mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, int256) external
        returns (uint256, uint256, uint256) => NONDET;
    function VARQLib.contraction(mapping(bytes32 => DataTypes.OtcState) storage, mapping(bytes32 => uint256) storage,
        mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, int256, bytes) external
        returns (uint256, uint256) => NONDET;
}
