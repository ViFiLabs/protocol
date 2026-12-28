// Entry file for the theta reading and the exit request's caller, from NGN's registered pool. Own file: that one start.

import "MetaVifi_LinkedssAMMHook_properties.spec";
import "setup/MetaVifi_LinkedssAMMHook_contraction_example_definitions.spec";

// The scene's valid-state setup word for word, then the start of the contraction example, where the pool is seeded and
// the caller is a user, not the keeper.
override function setupMetaVifiLinkedssAMMHookValidState(env e) {
    setupMetaVifiLinkedssAMMHook(e);
    requireMetaVifiLinkedssAMMHookInvariants(e);
    setupMsExampleStart(e, ghostMvOneCurrencyIssuer);
}

// NOTE: The rule as written, over the setup above; properties.conf takes it from any start.
use rule hlMsThetaIsThePoolsDOverItsGenesisD;
// NOTE: The rule as written, over the setup above; properties_guarantor_exit_paused.conf takes it from any start.
use rule rvMsGuarantorExitRequestRefusesACallerOtherThanTheKeeper;
