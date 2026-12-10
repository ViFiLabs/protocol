// The revert runner, VARQLib.contraction cut to a havoc past contraction's inLock. Own file: the lock refusal's cut.

import "MetaVifi_reverts_contraction_outside_lock.spec";

methods {
    // SAFE: inLock refuses a closed lock before this call; past it the havoc may leave any state, as the body may
    function VARQLib.contraction(mapping(bytes32 => DataTypes.OtcState) storage, mapping(bytes32 => uint256) storage,
        mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, int256, bytes) external
        returns (uint256, uint256) => HAVOC_ALL;
}

use rule rvMvContractionRefusesOutsideALock;
