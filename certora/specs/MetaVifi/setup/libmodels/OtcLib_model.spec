// OtcLib answered at its call sites: mutators write nothing and return free values; reads no mirror.

methods {
    // OtcLib, mutating.
    // UNSAFE: no OTC price, floor, observer word or book is written; no refusal is raised
    function OtcLib.setPrices(mapping(bytes32 => DataTypes.OtcState) storage,
        mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256, uint256) external => NONDET;
    function OtcLib.observe(address, mapping(bytes32 => DataTypes.Currency) storage, bytes32) external => NONDET;
    function OtcLib.setFloors(mapping(bytes32 => DataTypes.OtcState) storage,
        mapping(bytes32 => DataTypes.Currency) storage, bytes32, uint256, uint256) external => NONDET;
    function OtcLib.tryForward(mapping(bytes32 => DataTypes.OtcState) storage, mapping(bytes32 => uint256) storage,
        mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256) external returns (uint256, uint256)
        => NONDET;
    function OtcLib.tryForwardExactOut(mapping(bytes32 => DataTypes.OtcState) storage,
        mapping(bytes32 => uint256) storage, mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256)
        external returns (uint256, uint256) => NONDET;
    function OtcLib.tryReverse(mapping(bytes32 => DataTypes.OtcState) storage, mapping(bytes32 => uint256) storage,
        mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256) external returns (uint256, uint256)
        => NONDET;
    function OtcLib.tryReverseExactOut(mapping(bytes32 => DataTypes.OtcState) storage,
        mapping(bytes32 => uint256) storage, mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256)
        external returns (uint256, uint256) => NONDET;
}
