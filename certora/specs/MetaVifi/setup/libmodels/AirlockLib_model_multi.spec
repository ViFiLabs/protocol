// AirlockLib over the two currency keyed mirrors: free views but liquidCapacity, mutators writing nothing.

import "../currency/MetaVifi_currency_multi.spec";

// The removeDepth entry moves no depth book, a loss realization's included, so the six invariants over custody slack,
// live headroom, redemption supply and holders, parked fiat and the pool's redemption are not checked in that function.
methods {
    // AirlockLib, views.
    // UNSAFE: the pool reads come back free per call and drop UnknownCurrency
    function AirlockLib.residualDepth(mapping(bytes32 => DataTypes.Currency) storage, address, bytes32) external
        returns (uint256) => NONDET;
    function AirlockLib.liquidCapacity(mapping(bytes32 => DataTypes.Currency) storage, address, bytes32 id)
        external returns (uint256) => libLiquidCapacityKeyedCVL(id);
    // UNSAFE: the registration's key checks are cut, KeyMismatch never fires
    function AirlockLib._checkKeys(bytes32, DataTypes.Currency memory, address) internal => NONDET;

    // AirlockLib, mutating; the pull runs as written.
    // UNSAFE: writes no vpAMM, hub, headroom or depth book, no refusal
    function AirlockLib._mintvpAMM(address, PoolIdLibrary.PoolKey memory, bool, uint256, uint256) internal
        returns (uint128, uint256, uint256) => NONDET;
    function AirlockLib.pushvpAMM(address, DataTypes.Currency storage, uint256, uint256) external
        returns (uint256, uint256) => NONDET;
    function AirlockLib.pushToHub(DataTypes.Currency storage, uint256, uint256, uint256) external
        returns (uint256) => NONDET;
    function AirlockLib.pullFromHub(DataTypes.Currency storage, uint256, uint256) external
        returns (uint256) => NONDET;
    function AirlockLib.deployHubToHeadroom(DataTypes.Currency storage, uint256) external => NONDET;
    function AirlockLib.convertExcessHeadroom(DataTypes.Currency storage, uint256) external
        returns (uint256) => NONDET;
    function AirlockLib.removeDepth(mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256)
        external returns (uint256, uint256) => NONDET;
}

// Zero once the call's currency is terminated (AirlockLib.liquidCapacity), read from that id's row; otherwise free.
function libLiquidCapacityKeyedCVL(bytes32 id) returns uint256 {
    uint256 capacity;
    if (VALID_CURRENCY(id) && ghostMvCurrencyTerminated[id]) {
        return 0;
    }
    return capacity;
}
