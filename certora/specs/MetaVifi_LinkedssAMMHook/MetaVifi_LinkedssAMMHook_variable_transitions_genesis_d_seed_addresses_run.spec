// Entry file for the seed's genesis D at addresses a deployment can have. Own file: that start.

import "MetaVifi_LinkedssAMMHook_variable_transitions_genesis_d.spec";
import "setup/MetaVifi_LinkedssAMMHook_seed_addresses_definitions.spec";

// SCOPE: the one deposit is the Issuer's seed, whose depth is the sum of its two equal legs
override function dSsAMMMathCVL(uint256 x, uint256 y, uint256 a) returns uint256 {
    ghostSsAMMMathHits = ghostSsAMMMathHits + 1;
    msSeedBothLegs(x, y);
    return require_uint256(MS_SEED_DEPTH());
}

// The scene's valid-state setup word for word, then the seed's start.
override function setupMetaVifiLinkedssAMMHookValidState(env e) {
    setupMetaVifiLinkedssAMMHook(e);
    requireMetaVifiLinkedssAMMHookInvariants(e);
    setupMsSeedStartAtItsOwnAddresses(e, ghostMvOneCurrencyIssuer);
}

// NOTE: The rule as written, over the two functions above; variable_transitions_genesis_d.conf takes it from any
// start.
use rule rcMsTheSeedDepositRecordsAGenesisD;
