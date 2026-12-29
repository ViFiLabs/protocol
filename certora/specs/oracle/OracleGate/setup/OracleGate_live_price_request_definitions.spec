// The live price points with NGN's proof request bound at the registration, and every party a plain address.

import "OracleGate_rebind_same_print_point_definitions.spec";

// ==================== Definitions ====================

// Whether an address can be a deployed contract or an account: past the precompiles, and not the gate.
definition OG_PLAIN_ADDRESS(address a) returns bool = to_mathint(a) > 65535 && a != _OracleGate;

// The first real bind of the proof request, in the registration's own block.
function bindOgNgnFirstRequest(env eStart) {
    address zk = _OracleGate.zk();
    DataTypes.RateProofRequestParams request;
    require(ghostOzCvlProofRequestVerifier[zk][ghostOgCurrencyId] == request.verifier,
        "SCOPE: the OracleZk model starts with a request, which no step before the bind reads; it names one verifier");
    require(to_mathint(_OracleGate) > 65535, "TRUSTED: the gate is a deployed contract, not a precompile");
    require(OG_PLAIN_ADDRESS(zk) && OG_PLAIN_ADDRESS(request.verifier) && request.verifier != zk,
        "TRUSTED: OracleZk and the proof verifier are two deployed contracts, neither of them a precompile");
    require(request.parametersHash != to_bytes32(0), "SCOPE: the request names a parameters hash, as OracleZk demands");
    pinOgNgnSource(request);
    _OracleGate.bindProofRequest(eStart, ghostOgCurrencyId, request);
}

// A caller of the example.
function pinOgNgnCaller(env e) {
    require(OG_PLAIN_ADDRESS(e.msg.sender) && e.msg.sender != _OracleGate.zk()
        && e.msg.sender != ghostOzCvlProofRequestVerifier[_OracleGate.zk()][ghostOgCurrencyId],
        "SCOPE: the caller is an account of its own, none of the oracle's contracts and no precompile");
}

// The registration, the retune and the bind, then the price signed at hour 0 and its two blocks.
function setupOgABoundPriceAtTheLongestAge(env eStart, env eAccept, env eLive) {
    setupOgAPriceAtTheLongestAge(eStart, eAccept, eLive);
    bindOgNgnFirstRequest(eStart);
    pinOgNgnCaller(eStart);
    pinOgNgnCaller(eAccept);
    pinOgNgnCaller(eLive);
}

// The registration and the bind, then the first price signed and sent one hour later.
function setupOgTheFirstBoundPrice(env eStart, env eAccept) {
    setupOgTheFirstPrice(eStart, eAccept);
    bindOgNgnFirstRequest(eStart);
    pinOgNgnCaller(eStart);
    pinOgNgnCaller(eAccept);
}
