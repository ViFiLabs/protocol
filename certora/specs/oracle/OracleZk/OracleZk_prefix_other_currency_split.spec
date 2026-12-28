// A registration keeps another currency's URL prefix, short or long. Own file: a run with precise bit operations.

import "OracleZk_valid_state.spec";
import "setup/OracleZk_solo.spec";

// Storage keeps a string under 32 bytes in one word and a longer one in words of its own: one rule for each form.

// --- high_level ---

// OZ-HL-11a: registering a proof request keeps the bytes of another currency's URL prefix under 32 bytes.
// UNSAFE: drops a registered prefix past 128 bytes.
rule hlOzRegisterProofRequestKeepsAnotherCurrencysShortPrefixBytes(env e, bytes32 id, bytes32 otherId,
    DataTypes.RateProofRequestParams request)
{
    setupOracleZkValidState(e);
    require(otherId != id, "SCOPE: another currency than the registered one");

    address otherVerifierBefore; string otherPrefixBefore; bytes32 otherParametersHashBefore;
    otherVerifierBefore, otherPrefixBefore, otherParametersHashBefore = _OracleZk.proofRequests(e, otherId);
    require(otherPrefixBefore.length < 32, "SCOPE: the half with a stored prefix under 32 bytes");
    bytes32 otherPrefixHashBefore = keccak256(otherPrefixBefore);

    _OracleZk.registerProofRequest(e, id, request);

    address otherVerifierAfter; string otherPrefixAfter; bytes32 otherParametersHashAfter;
    otherVerifierAfter, otherPrefixAfter, otherParametersHashAfter = _OracleZk.proofRequests(e, otherId);

    assert(keccak256(otherPrefixAfter) == otherPrefixHashBefore,
        "a bind for one currency rewrites no other currency's short prefix");
}

// OZ-HL-11b: registering a proof request keeps another currency's URL prefix of 32 bytes or more.
// UNSAFE: drops a stored or registered prefix past 128 bytes; we lose longer ones
rule hlOzRegisterProofRequestKeepsAnotherCurrencysLongPrefixBytes(env e, bytes32 id, bytes32 otherId,
    DataTypes.RateProofRequestParams request)
{
    setupOracleZkValidState(e);
    require(otherId != id, "SCOPE: another currency than the registered one");

    address otherVerifierBefore; string otherPrefixBefore; bytes32 otherParametersHashBefore;
    otherVerifierBefore, otherPrefixBefore, otherParametersHashBefore = _OracleZk.proofRequests(e, otherId);
    require(otherPrefixBefore.length >= 32, "SCOPE: the half with a stored prefix of 32 bytes or more");
    bytes32 otherPrefixHashBefore = keccak256(otherPrefixBefore);

    _OracleZk.registerProofRequest(e, id, request);

    address otherVerifierAfter; string otherPrefixAfter; bytes32 otherParametersHashAfter;
    otherVerifierAfter, otherPrefixAfter, otherParametersHashAfter = _OracleZk.proofRequests(e, otherId);

    assert(keccak256(otherPrefixAfter) == otherPrefixHashBefore,
        "a bind for one currency rewrites no other currency's long prefix");
}
