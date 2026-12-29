// OracleGate for the scenes that do not compile it.

methods {
    function _.rate(bytes32 currencyId) external
        => ghostOgCvlRate256[calledContract][currencyId] expect uint256 UNRESOLVED;

    function _.isStale(bytes32 currencyId) external with (env e)
        => ogIsStaleCVL(calledContract, currencyId, e) expect bool UNRESOLVED;

    // UNSAFE: drops the refusal of an unregistered currency; the verdict is free and no gate state is kept
    function _.poke(bytes32 currencyId) external
        => ogPokeCVL(calledContract, currencyId) expect (bool, uint256, DataTypes.RejectReason) UNRESOLVED;

    // On the fix's chain only: the newest signed time the gate accepted, a dropped one too, a free answer per gate.
    function _.lastAcceptedPublishedAt(bytes32 currencyId) external
        => ghostOgCvlLastAcceptedPublishedAt64[calledContract][currencyId] expect uint64 UNRESOLVED;
}

// Keyed by the called gate and the currency id; fixed within a rule.
persistent ghost mapping(address => mapping(bytes32 => uint256)) ghostOgCvlRate256 {
    // SAFE: the gate keeps the accepted rate in a uint128 field
    axiom forall address gate. forall bytes32 id. ghostOgCvlRate256[gate][id] <= max_uint128;
}

persistent ghost mapping(address => mapping(bytes32 => uint64)) ghostOgCvlAcceptedAt64;

// On the fix's chain only: keyed by the called gate and the currency id; fixed within a rule.
persistent ghost mapping(address => mapping(bytes32 => uint64)) ghostOgCvlLastAcceptedPublishedAt64;

persistent ghost mapping(address => mapping(bytes32 => uint64)) ghostOgCvlTauStale64;

persistent ghost mapping(address => mapping(bytes32 => mathint)) ghostOgCvlPokeCount {
    init_state axiom forall address gate. forall bytes32 id. ghostOgCvlPokeCount[gate][id] == 0;
    // SAFE: a count of calls is never negative
    axiom forall address gate. forall bytes32 id. ghostOgCvlPokeCount[gate][id] >= 0;
}

// The gate's own staleness formula.
function ogIsStaleCVL(address gate, bytes32 currencyId, env e) returns bool {
    return e.block.timestamp - ghostOgCvlAcceptedAt64[gate][currencyId] > ghostOgCvlTauStale64[gate][currencyId];
}

function ogPokeCVL(address gate, bytes32 currencyId) returns (bool, uint256, DataTypes.RejectReason) {
    bool accepted;
    uint256 newRate;
    DataTypes.RejectReason reason;
    ghostOgCvlPokeCount[gate][currencyId] = ghostOgCvlPokeCount[gate][currencyId] + 1;
    return (accepted, newRate, reason);
}

function setupOracleGateCvl(address gate, bytes32 currencyId) {
    require(ghostOgCvlRate256[gate][currencyId] != 0,
        "UNSAFE: the pinned currency's rate is nonzero, unproven past the OracleGate scene");
}
