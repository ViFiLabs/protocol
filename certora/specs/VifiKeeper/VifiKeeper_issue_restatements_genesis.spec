// The hooks a genesis registers are the ones the Issuer signed. Own file: the
// genesis setup, which enters createCurrency.

import "setup/VifiKeeper_base.spec";
import "setup/VifiKeeper_solo.spec";
import "setup/VifiKeeper_genesis_seed_definitions.spec";

using VifiKeeperWitnessHarness as _VkWitness;

methods {
    function _VkWitness.seedConsentHashAtRateExt(ViFiFactory.CurrencyParams, uint256) external returns (bytes32)
        envfree;
}

// The rate the keeper's own witness read got (VifiKeeper._seedConsentHash): the scene's rate answer, free as
// before, and kept for the rule.
persistent ghost uint256 ghostVkWitnessRateRead256;

// The two hook addresses the factory was asked to register, kept for the rule.
persistent ghost address ghostVkRegisteredSsammHook;

persistent ghost address ghostVkRegisteredVarqHook;

// The scene's neighbour models, bound at every setup.
override function setupVifiKeeperModels() {
    setupVifiKeeperNeighbours();
}

// The scene's rate answer word for word, a free rate on each read, which the rule keeps.
override function vkRateCVL() returns uint256 {
    uint256 answer;
    ghostVkWitnessRateRead256 = answer;
    return answer;
}

// A registration moves the core's NAV (MetaVifi.registerCurrency), which the core model redraws; the rule keeps the
// hooks the factory registers.
override function onRegisterViFiFactoryCVL(env e, bytes32 id, ViFiFactory.CurrencyParams p) {
    mvRedrawNavCVL();
    ghostVkRegisteredSsammHook = p.ssammHook;
    ghostVkRegisteredVarqHook = p.varqHook;
}

// --- high_level ---

// VK-HL-68: createCurrency through the keeper registers only the hook addresses the Issuer's permit witness names.
// NOTE: Permit2 accepts the Issuer's signature over the witness the keeper builds from the same params the factory
// registers (VifiKeeper._createCurrency); VK-HL-67 shows the witness binds both hooks. The
// client's check of the hooks' CREATE2 addresses before the Issuer signs is off-chain (229e75f0).
rule hlVkCreateCurrencyRegistersOnlyTheHooksTheIssuerSigned(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit)
{
    setupVifiKeeper(e);
    vkRequireShortPayload(p, permit);

    createCurrency(e, p, permit);

    bytes32 signed = _VkWitness.seedConsentHashAtRateExt(p, ghostVkWitnessRateRead256);
    assert(ghostPermit2LastOwner == p.issuer && ghostPermit2LastWitness == signed
        && ghostPermit2SignatureValid[p.issuer][signed],
        "Permit2 checked the Issuer's signature over the witness of the params the keeper was given");
    assert(ghostVkRegisteredSsammHook == p.ssammHook && ghostVkRegisteredVarqHook == p.varqHook,
        "the factory registers the hooks those params name");
}
