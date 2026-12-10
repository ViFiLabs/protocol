// Each set-once binder of the core refuses a second binding, and its first binding is reached. Own file: no setup call.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// --- reverts ---

// MV-RV-247: once a vault is bound, the core refuses every further vault binding.
// NOTE: No setup call: the setup binds all three pointers; this rule reads every start, bound or not.
// NOTE: It carries the refusal the setter-filter twins leave out (VaultAlreadySet in setVault).
rule rvMvASecondVaultBindingReverts(env e, address vault_) {
    address vaultBefore = ghostMvVault;

    _MetaVifi.setVault@withrevert(e, vault_);
    bool reverted = lastReverted;

    assert(vaultBefore != 0 => reverted, "no vault binding returns once a vault is bound");
}

// MV-RV-248: once a factory is bound, the core refuses every further factory binding.
// NOTE: No setup call: the setup binds all three pointers; this rule reads every start, bound or not.
// NOTE: It carries the refusal the setter-filter twins leave out (FactoryAlreadySet in setFactory).
rule rvMvASecondFactoryBindingReverts(env e, address factory_) {
    address factoryBefore = ghostMvFactory;

    _MetaVifi.setFactory@withrevert(e, factory_);
    bool reverted = lastReverted;

    assert(factoryBefore != 0 => reverted, "no factory binding returns once a factory is bound");
}

// MV-RV-249: once a keeper is bound, the core refuses every further keeper binding.
// NOTE: No setup call: the setup binds all three pointers; this rule reads every start, bound or not.
// NOTE: It carries the refusal the setter-filter twins leave out (KeeperAlreadySet in setKeeper).
rule rvMvASecondKeeperBindingReverts(env e, address keeper_) {
    address keeperBefore = ghostMvKeeper;

    _MetaVifi.setKeeper@withrevert(e, keeper_);
    bool reverted = lastReverted;

    assert(keeperBefore != 0 => reverted, "no keeper binding returns once a keeper is bound");
}

// --- reachability ---

// MV-RC-236: on an unwired core, a first vault binding returns, and a second binding call follows it.
// NOTE: The second-binding rule's bound start, reached through a real first binding; then its call runs.
rule rcMvASecondVaultBindingIsCalledAfterTheFirstReturns(env e1, env e2, address vault1, address vault2) {
    address vaultBefore = ghostMvVault;

    _MetaVifi.setVault(e1, vault1);
    address vaultBetween = ghostMvVault;

    _MetaVifi.setVault@withrevert(e2, vault2);

    satisfy(vaultBefore == 0 && vaultBetween == vault1 && vaultBetween != 0,
        "a first vault binding returns from the unwired core and a second binding call is made");
}

// MV-RC-237: on an unwired core, a first factory binding returns, and a second binding call follows it.
// NOTE: The second-binding rule's bound start, reached through a real first binding; then its call runs.
rule rcMvASecondFactoryBindingIsCalledAfterTheFirstReturns(env e1, env e2, address factory1, address factory2) {
    address factoryBefore = ghostMvFactory;

    _MetaVifi.setFactory(e1, factory1);
    address factoryBetween = ghostMvFactory;

    _MetaVifi.setFactory@withrevert(e2, factory2);

    satisfy(factoryBefore == 0 && factoryBetween == factory1 && factoryBetween != 0,
        "a first factory binding returns from the unwired core and a second binding call is made");
}

// MV-RC-238: on an unwired core, a first keeper binding returns, and a second binding call follows it.
// NOTE: The second-binding rule's bound start, reached through a real first binding; then its call runs.
rule rcMvASecondKeeperBindingIsCalledAfterTheFirstReturns(env e1, env e2, address keeper1, address keeper2) {
    address keeperBefore = ghostMvKeeper;

    _MetaVifi.setKeeper(e1, keeper1);
    address keeperBetween = ghostMvKeeper;

    _MetaVifi.setKeeper@withrevert(e2, keeper2);

    satisfy(keeperBefore == 0 && keeperBetween == keeper1 && keeperBetween != 0,
        "a first keeper binding returns from the unwired core and a second binding call is made");
}
