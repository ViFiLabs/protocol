// A registration's frame for the core's wiring. Own file: no setup, the one door the wiring rule leaves out.

import "MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";

// MV-VT-52: a currency registration never moves the vault, factory or keeper address.
// NOTE: The registration lane of MV-VT-10 (vtMvWiringIsSetOnce), the one door it filters out. No setup and no
// premise: any id, any terms, from any state. The filter spells out REGISTRATION_DOOR_MV's selector, which this
// scene's imports do not bring in.
rule vtMvARegistrationNeverMovesTheWiring(env e, method f, calldataarg args)
filtered {
    f -> f.selector == sig:registerCurrency(bytes32, DataTypes.Currency, GenesisMath.Genesis, uint256).selector
} {
    address vaultBefore = ghostMvVault;
    address factoryBefore = ghostMvFactory;
    address keeperBefore = ghostMvKeeper;

    f(e, args);

    assert(ghostMvVault == vaultBefore && ghostMvFactory == factoryBefore && ghostMvKeeper == keeperBefore,
        "a registration moves no vault, factory or keeper");
}
