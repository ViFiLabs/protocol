// Each set-once binder of the core refuses a caller the governance does not allow. Own file: no setup, the gate alone.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// --- reverts ---

// MV-RV-252: only a caller the governance allows at once can bind the core's vault.
// NOTE: No setup call: from every start, bound or not, the gate refuses before the once and zero checks.
rule rvMvAVaultBindingRefusesACallerTheGovernanceDoesNotAllow(env e, address vault_) {
    bool notAllowed = !mvGovernanceAllows(e.msg.sender, sig:setVault(address).selector);

    _MetaVifi.setVault@withrevert(e, vault_);
    bool reverted = lastReverted;

    assert(notAllowed => reverted, "only a caller the governance allows binds the vault");
}

// MV-RV-253: only a caller the governance allows at once can bind the core's factory.
// NOTE: No setup call: from every start, bound or not, the gate refuses before the once and zero checks.
rule rvMvAFactoryBindingRefusesACallerTheGovernanceDoesNotAllow(env e, address factory_) {
    bool notAllowed = !mvGovernanceAllows(e.msg.sender, sig:setFactory(address).selector);

    _MetaVifi.setFactory@withrevert(e, factory_);
    bool reverted = lastReverted;

    assert(notAllowed => reverted, "only a caller the governance allows binds the factory");
}

// MV-RV-254: only a caller the governance allows at once can bind the core's keeper.
// NOTE: No setup call: from every start, bound or not, the gate refuses before the once and zero checks.
rule rvMvAKeeperBindingRefusesACallerTheGovernanceDoesNotAllow(env e, address keeper_) {
    bool notAllowed = !mvGovernanceAllows(e.msg.sender, sig:setKeeper(address).selector);

    _MetaVifi.setKeeper@withrevert(e, keeper_);
    bool reverted = lastReverted;

    assert(notAllowed => reverted, "only a caller the governance allows binds the keeper");
}
