// Registering a proof request stores the trusted URL prefix's bytes for its currency. Own file: a run with precise bit operations.

import "OracleZk_valid_state.spec";
import "setup/OracleZk_solo.spec";
import "setup/OracleZk_prefix_bytes_definitions.spec";

// The stored URL prefix against the one handed in, word by word below its length, the bytes past it zeroed, through
// the scene's reader: no byte by index, as the Prover keeps a calldata string's bytes and words apart; no hash.

// --- high_level ---

// OZ-HL-10: registering a proof request stores the given trusted URL prefix's bytes for its currency.
// UNSAFE: drops a prefix past 128 bytes.
rule hlOzRegisterProofRequestStoresThePrefixBytesItIsGiven(env e, DataTypes.RateProofRequestParams request,
    uint256 k)
{
    setupOracleZkValidState(e);

    _OracleZk.registerProofRequest(e, ghostOzCurrencyId, request);

    bytes32 storedWord = _OracleZkPrefixReader.storedPrefixWordAt(ghostOzCurrencyId, k);
    bytes32 givenWord = _OracleZkPrefixReader.wordAt(request.trustedUrlPrefix, k);

    assert(32 * k < request.trustedUrlPrefix.length => storedWord == givenWord,
        "the currency's request keeps the prefix bytes handed in");
}
