// Entry file for the swap refusal rule, the two pools as built and bound. Own file: the joint scene's admitted start.

import "MetaVifi_LinkedssAMMHook_properties_swap_refusal.spec";
import "setup/MetaVifi_LinkedssAMMHook_admitted_start_definitions.spec";
import "../hooks/ssAMMHook/setup/ssAMMHook_admitted_start_definitions.spec";

using AirlockLib as _MsStartAirlockLib;
using AycLib as _MsStartAycLib;
using GuarantorLib as _MsStartGuarantorLib;
using MintLib as _MsStartMintLib;
using OtcLib as _MsStartOtcLib;
using TerminationLib as _MsStartTerminationLib;
using VARQLib as _MsStartVARQLib;
using WaterfallLib as _MsStartWaterfallLib;

// The scene's contracts, which the hook's start refuses as its PoolManager or a leg: both harnesses, the helper,
// the two venue stand-ins and the core's eight external libraries.
definition SS_START_SCENE_CONTRACT(address a) returns bool =
    a == _ssAMMHook || a == _MetaVifi || a == _HelperCVL || a == _AycVenueA || a == _AycVenueB
    || a == _MsStartAirlockLib || a == _MsStartAycLib || a == _MsStartGuarantorLib || a == _MsStartMintLib
    || a == _MsStartOtcLib || a == _MsStartTerminationLib || a == _MsStartVARQLib || a == _MsStartWaterfallLib;

// The scene's valid-state setup word for word, then the hook's admitted start and the joint scene's, so a
// counterexample does not start from a pool no factory opens or a key v4 does not admit.
override function setupMetaVifiLinkedssAMMHookValidState(env e) {
    setupMetaVifiLinkedssAMMHook(e);
    requireMetaVifiLinkedssAMMHookInvariants(e);
    requireSsAMMHookAdmittedStart();
    requireMetaVifiLinkedssAMMHookAdmittedStart();
}

// The call's key is the key the hook is bound to, as v4's dispatch hands it.
override function setupMetaVifiLinkedssAMMHookCallKey(PoolIdLibrary.PoolKey key) {
    setupMetaVifiLinkedssAMMHookSwapKey(key);
}

// NOTE: The rule as written, over the setup above.
use rule rvMsAStableSwapRefusesATerminatedCurrency;
