// AirlockLib's pool functions over the two currency keyed mirrors: free views but a terminated currency's capacity,
// mutators writing nothing; pushToHub, pullFromHub, deployHubToHeadroom and convertExcessHeadroom run as code.

import "../currency/MetaVifi_currency_multi.spec";

methods {
    // AirlockLib, views.
    // UNSAFE: the pool reads come back free per call and drop UnknownCurrency
    function AirlockLib.residualDepth(mapping(bytes32 => DataTypes.Currency) storage, address, bytes32) external
        returns (uint256) => NONDET;
    function AirlockLib.liquidCapacity(mapping(bytes32 => DataTypes.Currency) storage, address, bytes32 id)
        external returns (uint256) => libLiquidCapacityKeyedPartialCVL(id);
    // UNSAFE: the registration's key checks are cut, KeyMismatch never fires
    function AirlockLib._checkKeys(bytes32, DataTypes.Currency memory, address) internal => NONDET;

    // AirlockLib, pool mutators; the pull runs as written.
    // UNSAFE: writes no vpAMM position or depth book, no refusal
    function AirlockLib._mintvpAMM(address, PoolIdLibrary.PoolKey memory, bool, uint256, uint256) internal
        returns (uint128, uint256, uint256) => NONDET;
    function AirlockLib.pushvpAMM(address, DataTypes.Currency storage, uint256, uint256) external
        returns (uint256, uint256) => NONDET;
    function AirlockLib.removeDepth(mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256)
        external returns (uint256, uint256) => NONDET;
}

// Zero once the call's currency is terminated (AirlockLib.liquidCapacity), read from that id's row; otherwise free.
function libLiquidCapacityKeyedPartialCVL(bytes32 id) returns uint256 {
    uint256 capacity;
    if (VALID_CURRENCY(id) && ghostMvCurrencyTerminated[id]) {
        return 0;
    }
    return capacity;
}
