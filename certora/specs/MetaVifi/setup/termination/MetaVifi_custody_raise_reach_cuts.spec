// The one cut of the custody raise's reach: a path that starts to close a currency ends there.

methods {
    // SCOPE: a path that starts to close a currency ends there, so the witness is a raise that closes none
    function TerminationLib.runTermination(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        DataTypes.AycRegistry storage, mapping(address => uint256) storage, DataTypes.CoreContext memory,
        bytes32) internal returns (uint256, uint256, uint256) => custodyRaiseNoCloseCVL();
}

function custodyRaiseNoCloseCVL() returns (uint256, uint256, uint256) {
    require(false, "SCOPE: a forced termination ends the path");
    return (0, 0, 0);
}
