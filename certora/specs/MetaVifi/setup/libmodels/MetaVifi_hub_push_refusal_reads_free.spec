// What a hub push reads only to refuse, answered free per call: the unbooked loss, the NAV and the desk's check.

import "WaterfallLib_navwad_free.spec";

methods {
    // SAFE: a free loss per call; a push reads it only through the deployable float, its ceiling, so it only adds paths
    function WaterfallLib.impairmentResidual(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        uint256, uint256, address, DataTypes.AycRegistry storage, mapping(address => uint256) storage)
        external returns (uint256, uint256) => NONDET;

    // SAFE: the check is a view that returns or reverts; one that always returns only adds paths
    function OtcLib.checkMove(mapping(bytes32 => DataTypes.OtcState) storage,
        mapping(bytes32 => DataTypes.Currency) storage, bytes32, uint256, uint256) external => NONDET;
}
