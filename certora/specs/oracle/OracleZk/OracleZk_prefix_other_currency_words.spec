// A registration keeps another currency's long URL prefix, read word by word. Own file: its own reader in the scene.

import "OracleZk_valid_state.spec";
import "setup/OracleZk_solo.spec";
import "setup/OracleZk_prefix_other_currency_words_definitions.spec";

// --- high_level ---

// OZ-HL-11c: registering a proof request keeps another currency's long URL prefix, its length and every word.
// NOTE: The word's number k is free, so the rule covers each word of the prefix; it hashes no string.
// UNSAFE: drops a stored or registered prefix past 128 bytes; we lose longer ones
rule hlOzRegisterProofRequestKeepsAnotherCurrencysLongPrefixWords(env e, bytes32 id, bytes32 otherId, uint256 k,
    DataTypes.RateProofRequestParams request)
{
    setupOracleZkValidState(e);
    require(otherId != id, "SCOPE: another currency than the registered one");

    uint256 lengthBefore; bytes32 wordBefore;
    lengthBefore, wordBefore = _OracleZkPrefixWordReader.storedPrefixLengthAndWordAt(otherId, k);
    require(lengthBefore >= 32, "SCOPE: a stored prefix of 32 bytes or more; OZ-HL-11a has the shorter ones");

    _OracleZk.registerProofRequest(e, id, request);

    uint256 lengthAfter; bytes32 wordAfter;
    lengthAfter, wordAfter = _OracleZkPrefixWordReader.storedPrefixLengthAndWordAt(otherId, k);

    assert(lengthAfter == lengthBefore && wordAfter == wordBefore,
        "a bind for one currency rewrites no word of another currency's long prefix");
}
