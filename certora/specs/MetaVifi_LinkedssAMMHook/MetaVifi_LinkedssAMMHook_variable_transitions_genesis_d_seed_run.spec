// Entry file for the genesis D rules at the Issuer's seed, the deposit that opens the pool. Own file: that start.

import "MetaVifi_LinkedssAMMHook_variable_transitions_genesis_d.spec";
import "setup/MetaVifi_LinkedssAMMHook_guarantor_examples_definitions.spec";

methods {
    // SCOPE: _salt for one owner alone, the Issuer; for it the value is the code's own, the address as a word
    function GuarantorLib._salt(address owner) internal returns (bytes32) => msSeedOwnerSaltCVL(owner);
}

function msSeedOwnerSaltCVL(address owner) returns bytes32 {
    require(owner == ghostMvOneCurrencyIssuer, "SCOPE: the keeper names the Issuer as the seed's owner");
    return to_bytes32(require_uint256(to_mathint(owner)));
}

// SCOPE: the one deposit is the Issuer's seed, whose depth is the sum of its two equal legs
override function dSsAMMMathCVL(uint256 x, uint256 y, uint256 a) returns uint256 {
    ghostSsAMMMathHits = ghostSsAMMMathHits + 1;
    require(to_mathint(x) == MS_SEED_FT() && to_mathint(y) == MS_SEED_RWA_FIAT() * 1000000000000,
        "SCOPE: the keeper deposits both legs of the seed, 13,954,500 each");
    return require_uint256(MS_SEED_DEPTH());
}

// The scene's valid-state setup word for word, then the start above.
override function setupMetaVifiLinkedssAMMHookValidState(env e) {
    setupMetaVifiLinkedssAMMHook(e);
    requireMetaVifiLinkedssAMMHookInvariants(e);
    setupMsSeedExampleStart(e, ghostMvOneCurrencyIssuer);
}

// NOTE: The three rules as written, over the setup above. variable_transitions_genesis_d.conf takes them from any
// start.
use rule vtMsOnlyTheSeedDepositWritesTheGenesisDOnce;
use rule vtMsTheGenesisDWrittenIsThePoolsDAfterTheDeposit;
use rule rcMsTheSeedDepositRecordsAGenesisD;
