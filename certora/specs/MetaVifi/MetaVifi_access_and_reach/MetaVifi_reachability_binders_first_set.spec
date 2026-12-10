// Governance's first binding of the vault, factory and keeper on an unwired core. Own file: it runs with no setup call.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// --- reachability ---

// MV-RC-60: on an unwired core, governance's first vault binding can return and bind the vault.
// NOTE: No setup call: the setup binds all three pointers, so no first binding could run.
rule rcMvTheFirstVaultBindingReturnsOnAnUnwiredCore(env e, address vault_) {
    address vaultBefore = ghostMvVault;

    _MetaVifi.setVault(e, vault_);

    satisfy(vaultBefore == 0 && ghostMvVault == vault_, "the first vault binding returns and binds the vault");
}

// MV-RC-61: on an unwired core, governance's first factory binding can return and bind the factory.
// NOTE: No setup call: the setup binds all three pointers, so no first binding could run.
rule rcMvTheFirstFactoryBindingReturnsOnAnUnwiredCore(env e, address factory_) {
    address factoryBefore = ghostMvFactory;

    _MetaVifi.setFactory(e, factory_);

    satisfy(factoryBefore == 0 && ghostMvFactory == factory_,
        "the first factory binding returns and binds the factory");
}

// MV-RC-62: on an unwired core, governance's first keeper binding can return and bind the keeper.
// NOTE: No setup call: the setup binds all three pointers, so no first binding could run.
rule rcMvTheFirstKeeperBindingReturnsOnAnUnwiredCore(env e, address keeper_) {
    address keeperBefore = ghostMvKeeper;

    _MetaVifi.setKeeper(e, keeper_);

    satisfy(keeperBefore == 0 && ghostMvKeeper == keeper_, "the first keeper binding returns and binds the keeper");
}
