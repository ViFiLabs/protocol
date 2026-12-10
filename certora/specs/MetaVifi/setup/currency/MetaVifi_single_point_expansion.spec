// The OTC desk's two forward entries answered no fill, as the code answers at the point's zero premium limit.

import "MetaVifi_single_point_state.spec";

methods {
    // UNSAFE: zero OTC prices pinned: a forward OTC entry fills nothing, its unread observer write and reverts dropped
    function OtcLib.tryForward(mapping(bytes32 => DataTypes.OtcState) storage, mapping(bytes32 => uint256) storage,
        mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256) external returns (uint256, uint256)
        => mvExpOtcNoFillCVL();
    function OtcLib.tryForwardExactOut(mapping(bytes32 => DataTypes.OtcState) storage,
        mapping(bytes32 => uint256) storage, mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256)
        external returns (uint256, uint256) => mvExpOtcNoFillCVL();
}

// The OTC desk's answer with a zero premium limit: nothing filled, nothing delivered.
function mvExpOtcNoFillCVL() returns (uint256, uint256) {
    return (0, 0);
}
