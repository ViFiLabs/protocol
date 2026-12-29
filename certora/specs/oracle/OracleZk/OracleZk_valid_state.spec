// OracleZk invariants: rates dated, not ahead; requests name a params hash and a coded verifier; guard open. Own file: others import it.

import "setup/OracleZk_base.spec";
import "setup/OracleZk_definitions.spec";

// OZ-VS-01: a currency's stored rate never lacks the signed time it was published at.
invariant printWithARateCarriesItsSignedTime(env e)
    ghostOzPrintRate128 != 0 => ghostOzPrintPublishedAt64 != 0
filtered { f -> !EXCLUDED_FUNCTION_OZ(f) } { preserved with (env eFunc) { SETUP_CORE_OZ(e, eFunc); } }

// OZ-VS-02: a bound proof request always names a parameters hash.
invariant boundRequestCarriesAParametersHash(env e)
    ghostOzProofRequestVerifier != 0 => ghostOzProofRequestParametersHash != to_bytes32(0)
filtered { f -> !EXCLUDED_FUNCTION_OZ(f) } { preserved with (env eFunc) { SETUP_CORE_OZ(e, eFunc); } }

// OZ-VS-03: a currency's bound proof request always names a verifier that holds code.
invariant boundRequestVerifierHasCode(env e)
    ghostOzProofRequestVerifier != 0 => nativeCodesize[ghostOzProofRequestVerifier] > 0
filtered { f -> !EXCLUDED_FUNCTION_OZ(f) } { preserved with (env eFunc) { SETUP_CORE_OZ(e, eFunc); } }

// OZ-VS-04: the reentrancy guard of OracleZk rests open between calls.
invariant reentrancyGuardRestsNotEntered(env e)
    ghostOzReentrancyStatus256 == NOT_ENTERED_CVL()
filtered { f -> !EXCLUDED_FUNCTION_OZ(f) } { preserved with (env eFunc) { SETUP_CORE_OZ(e, eFunc); } }

// OZ-VS-05: a currency's stored rate is never dated after the current block.
invariant printNotStampedAfterNow(env e)
    ghostOzPrintPublishedAt64 <= e.block.timestamp
filtered { f -> !EXCLUDED_FUNCTION_OZ(f) } { preserved with (env eFunc) { SETUP_CORE_OZ(e, eFunc); } }

// OZ-VS-07: a currency without a bound verifier carries no parameters hash.
invariant unboundRequestCarriesNoParametersHash(env e)
    ghostOzProofRequestVerifier == 0 => ghostOzProofRequestParametersHash == to_bytes32(0)
filtered { f -> !EXCLUDED_FUNCTION_OZ(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_OZ(e, eFunc);
        require(nativeCodesize[0] == 0, "SAFE: EVM semantics; the zero address holds no code");
    }
}

// OZ-VS-08: a currency's stored print is never signed in an epoch after its verifier's current one.
// TRUSTED: a verifier's current epoch never falls, as Reclaim only adds epochs; the model fixes it within a rule.
invariant printEpochNotAfterTheVerifiersCurrentEpoch(env e)
    ghostOzPrintRate128 != 0 => ghostOzPrintEpoch32 <= ghostRvCurrentEpoch32[ghostOzProofRequestVerifier]
filtered { f -> !EXCLUDED_FUNCTION_OZ(f) } { preserved with (env eFunc) { SETUP_CORE_OZ(e, eFunc); } }

// OZ-VS-09: a bound request's source age stays between the smallest and the largest allowed.
// NOTE: An unbound request's source age is never above the largest.
invariant storedRequestSourceAgeWithinItsLimits(env e)
    ghostOzProofRequestMaxSourceAge64 <= to_mathint(_OracleZk.MAX_SOURCE_AGE_LIMIT())
        && (ghostOzProofRequestVerifier != 0
            => ghostOzProofRequestMaxSourceAge64 >= to_mathint(_OracleZk.MIN_SOURCE_AGE()))
filtered { f -> !EXCLUDED_FUNCTION_OZ(f) } { preserved with (env eFunc) { SETUP_CORE_OZ(e, eFunc); } }
