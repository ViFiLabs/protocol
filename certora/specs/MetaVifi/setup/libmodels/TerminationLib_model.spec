// TerminationLib answered at its call sites: a free view; mutators write nothing, return free values; reads no mirror.

methods {
    // TerminationLib, view.
    // UNSAFE: theta is free per call and drops UnknownCurrency
    function TerminationLib.theta(mapping(bytes32 => DataTypes.Currency) storage, mapping(bytes32 => uint256) storage,
        bytes32) external returns (uint256) => NONDET;

    // TerminationLib, mutating.
    // UNSAFE: no clock, pause copy, claim or termination is written; refusals drop
    function TerminationLib.claimRent(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        DataTypes.AycRegistry storage, mapping(address => uint256) storage, DataTypes.CoreContext, bytes32, address)
        external returns (uint256) => NONDET;
    function TerminationLib.claimFiat(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        DataTypes.AycRegistry storage, mapping(address => uint256) storage, DataTypes.CoreContext, bytes32, uint256)
        external returns (uint256) => NONDET;
    function TerminationLib.syncTheta(mapping(bytes32 => DataTypes.Currency) storage,
        mapping(bytes32 => DataTypes.ThetaClock) storage, mapping(bytes32 => uint256) storage,
        mapping(bytes32 => uint256) storage, mapping(bytes32 => uint256) storage, bytes32, uint256) external
        returns (DataTypes.ThetaOutcome) => NONDET;
    // TerminationLib.pause (09b858ed: the core's pause checks and the old repause) runs as code: no entry
    function TerminationLib.terminate(address, DataTypes.Currency storage, bytes32, uint256, uint256) external
        returns (uint256, uint256) => NONDET;
    // UNSAFE: the seed's genesis D is not written, so genesisDOf keeps its pre value (TerminationLib.recordGenesisD)
    function TerminationLib.recordGenesisD(mapping(bytes32 => DataTypes.Currency) storage,
        mapping(bytes32 => uint256) storage, bytes32) external => NONDET;
}
