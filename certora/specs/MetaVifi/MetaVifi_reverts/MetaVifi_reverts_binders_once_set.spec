// Each set-once binder of the core refuses a second binding, and its first binding is reached; a venue cap cut
// passes, and a cap step with ether is refused. Own file: the binder refusals make no setup call.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_just_deployed_core_definitions.spec";

// --- reverts ---

// MV-RV-247: once a vault is bound, the core refuses every further vault binding.
// NOTE: No setup call: the setup binds all three pointers; this rule reads every start, bound or not.
// NOTE: It carries the refusal the setter-filter twins leave out (VaultAlreadySet in setVault).
// UNSAFE: its example is borrowed, read, not run; the first binding refuses the second; we lose other starts
rule rvMvASecondVaultBindingReverts(env e, address vault_) {
    address vaultBefore = ghostMvVault;

    _MetaVifi.setVault@withrevert(e, vault_);
    bool reverted = lastReverted;

    assert(vaultBefore != 0 => reverted, "no vault binding returns once a vault is bound");
}

// MV-RV-248: once a factory is bound, the core refuses every further factory binding.
// NOTE: No setup call: the setup binds all three pointers; this rule reads every start, bound or not.
// NOTE: It carries the refusal the setter-filter twins leave out (FactoryAlreadySet in setFactory).
// UNSAFE: its example is borrowed, read, not run; the first binding refuses the second; we lose other starts
rule rvMvASecondFactoryBindingReverts(env e, address factory_) {
    address factoryBefore = ghostMvFactory;

    _MetaVifi.setFactory@withrevert(e, factory_);
    bool reverted = lastReverted;

    assert(factoryBefore != 0 => reverted, "no factory binding returns once a factory is bound");
}

// MV-RV-249: once a keeper is bound, the core refuses every further keeper binding.
// NOTE: No setup call: the setup binds all three pointers; this rule reads every start, bound or not.
// NOTE: It carries the refusal the setter-filter twins leave out (KeeperAlreadySet in setKeeper).
// UNSAFE: its example is borrowed, read, not run; the first binding refuses the second; we lose other starts
rule rvMvASecondKeeperBindingReverts(env e, address keeper_) {
    address keeperBefore = ghostMvKeeper;

    _MetaVifi.setKeeper@withrevert(e, keeper_);
    bool reverted = lastReverted;

    assert(keeperBefore != 0 => reverted, "no keeper binding returns once a keeper is bound");
}

// MV-RV-136: gas caps kept, an allowed caller's step to or below a listed venue's cap passes.
// NOTE: Allowed means at once, with no governance delay.
rule rvMvACapCutAlwaysPasses(env e, address venue, uint256 newCap) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    // A newCap of max_uint256 is AYC_KEEP_EXPOSURE_CAP, which keeps the exposure cap: a call with it steps no cap
    bool cut = stepCapCallerAllowedMV(e) && STEP_CAP_NO_ETHER_MV(e) && STEP_CAP_VENUE_LISTED_MV(venue)
        && to_mathint(newCap) <= ghostMvAycParamsExposureCap256[venue] && newCap != max_uint256;

    // Both gas caps kept: AYC_KEEP_GAS_CAP is 0, so the step moves the exposure cap alone
    _MetaVifi.stepAdapterCap@withrevert(e, venue, newCap, 0, 0);
    bool reverted = lastReverted;

    assert(cut => !reverted, "a cap cut for a listed venue never fails");
}

// MV-RV-136a: a venue cap step that carries ether is refused.
// NOTE: No setup: stepAdapterCap is not payable, so the refusal holds in every state, for any gas caps.
rule rvMvStepAdapterCapRefusesACallWithEther(env e, address venue, uint256 newCap, uint256 readGas,
    uint256 writeGas)
{
    bool noEther = STEP_CAP_NO_ETHER_MV(e);

    _MetaVifi.stepAdapterCap@withrevert(e, venue, newCap, readGas, writeGas);
    bool reverted = lastReverted;

    assert(!noEther => reverted, "a cap step that carries ether is refused");
}

// --- reachability ---

// MV-RC-236: on an unwired core, a first vault binding returns and a second is called.
// NOTE: The second-binding rule's bound start, reached through a real first binding; then its call runs.
// NOTE: The core starts as its constructor leaves it, on the config's limits. Both callers may bind and send no ether,
// so only the vault already bound can stop the second call.
rule rcMvASecondVaultBindingIsCalledAfterTheFirstReturns(env e1, env e2, address vault1, address vault2) {
    setupMvTwoBindings(e1, e2, vault1, vault2, sig:setVault(address).selector);
    address vaultBefore = ghostMvVault;

    _MetaVifi.setVault(e1, vault1);
    address vaultBetween = ghostMvVault;

    _MetaVifi.setVault@withrevert(e2, vault2);

    satisfy(vaultBefore == 0 && vaultBetween == vault1 && vaultBetween != 0,
        "a first vault binding returns from the unwired core and a second binding call is made");
}

// MV-RC-237: on an unwired core, a first factory binding returns and a second is called.
// NOTE: The second-binding rule's bound start, reached through a real first binding; then its call runs.
// NOTE: The core starts as its constructor leaves it, on the config's limits. Both callers may bind and send no ether,
// so only the factory already bound can stop the second call.
rule rcMvASecondFactoryBindingIsCalledAfterTheFirstReturns(env e1, env e2, address factory1, address factory2) {
    setupMvTwoBindings(e1, e2, factory1, factory2, sig:setFactory(address).selector);
    address factoryBefore = ghostMvFactory;

    _MetaVifi.setFactory(e1, factory1);
    address factoryBetween = ghostMvFactory;

    _MetaVifi.setFactory@withrevert(e2, factory2);

    satisfy(factoryBefore == 0 && factoryBetween == factory1 && factoryBetween != 0,
        "a first factory binding returns from the unwired core and a second binding call is made");
}

// MV-RC-238: on an unwired core, a first keeper binding returns and a second is called.
// NOTE: The second-binding rule's bound start, reached through a real first binding; then its call runs.
// NOTE: The core starts as its constructor leaves it, on the config's limits. Both callers may bind and send no ether,
// so only the keeper already bound can stop the second call.
rule rcMvASecondKeeperBindingIsCalledAfterTheFirstReturns(env e1, env e2, address keeper1, address keeper2) {
    setupMvTwoBindings(e1, e2, keeper1, keeper2, sig:setKeeper(address).selector);
    address keeperBefore = ghostMvKeeper;

    _MetaVifi.setKeeper(e1, keeper1);
    address keeperBetween = ghostMvKeeper;

    _MetaVifi.setKeeper@withrevert(e2, keeper2);

    satisfy(keeperBefore == 0 && keeperBetween == keeper1 && keeperBetween != 0,
        "a first keeper binding returns from the unwired core and a second binding call is made");
}
