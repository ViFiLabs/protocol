// OracleZk for the scenes that do not compile it.

methods {
    function _.latestPrint(bytes32 currencyId) external with (env e)
        => ozLatestPrintCVL(calledContract, currencyId, e) expect (uint256, uint64) UNRESOLVED;

    // SAFE: the URL prefix comes back free, since the gate reads only the verifier
    function _.proofRequests(bytes32 currencyId) external
        => ozProofRequestsCVL(calledContract, currencyId) expect (address, string, bytes32) UNRESOLVED;

    // UNSAFE: drops the refusals of a codeless verifier, a zero hash and a bad URL prefix, so a bind always lands
    function _.registerProofRequest(bytes32 currencyId, DataTypes.RateProofRequestParams request) external
        => ozRegisterProofRequestCVL(calledContract, currencyId, request) expect void UNRESOLVED;
}

// Keyed by the called store and the currency id; no print is written within a rule.
persistent ghost mapping(address => mapping(bytes32 => uint256)) ghostOzCvlPrintRate256 {
    // SAFE: the store keeps the print's rate in a uint128 field
    axiom forall address zk. forall bytes32 id. ghostOzCvlPrintRate256[zk][id] <= max_uint128;
}

persistent ghost mapping(address => mapping(bytes32 => uint64)) ghostOzCvlPrintPublishedAt64;

persistent ghost mapping(address => mapping(bytes32 => address)) ghostOzCvlProofRequestVerifier;

persistent ghost mapping(address => mapping(bytes32 => bytes32)) ghostOzCvlProofRequestParametersHash;

persistent ghost mapping(address => mapping(bytes32 => mathint)) ghostOzCvlRegisterCount {
    init_state axiom forall address zk. forall bytes32 id. ghostOzCvlRegisterCount[zk][id] == 0;
    // SAFE: a count of calls is never negative
    axiom forall address zk. forall bytes32 id. ghostOzCvlRegisterCount[zk][id] >= 0;
}

function ozLatestPrintCVL(address zk, bytes32 currencyId, env e) returns (uint256, uint64) {
    require(ghostOzCvlPrintPublishedAt64[zk][currencyId] <= e.block.timestamp,
        "PROVED: printNotStampedAfterNow (OracleZk)");
    return (ghostOzCvlPrintRate256[zk][currencyId], ghostOzCvlPrintPublishedAt64[zk][currencyId]);
}

function ozProofRequestsCVL(address zk, bytes32 currencyId) returns (address, string, bytes32) {
    string trustedUrlPrefix;
    return (
        ghostOzCvlProofRequestVerifier[zk][currencyId],
        trustedUrlPrefix,
        ghostOzCvlProofRequestParametersHash[zk][currencyId]
    );
}

function ozRegisterProofRequestCVL(address zk, bytes32 currencyId, DataTypes.RateProofRequestParams request) {
    ghostOzCvlProofRequestVerifier[zk][currencyId] = request.verifier;
    ghostOzCvlProofRequestParametersHash[zk][currencyId] = request.parametersHash;
    ghostOzCvlRegisterCount[zk][currencyId] = ghostOzCvlRegisterCount[zk][currencyId] + 1;
}

function setupOracleZkCvl(address zk, bytes32 currencyId) {
    require(ghostOzCvlProofRequestVerifier[zk][currencyId] != 0,
        "TRUSTED: the pinned currency has a bound proof request when the scene starts, as the wired deployment has it");
}
