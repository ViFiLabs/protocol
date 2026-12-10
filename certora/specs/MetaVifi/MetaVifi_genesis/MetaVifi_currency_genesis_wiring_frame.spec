// A registration's frame for the core's wiring. Own file: no setup, the one door the wiring rule leaves out.

import "MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";

// MV-VT-52: a currency registration never moves the vault, factory or keeper address.
// NOTE: No setup and no premise: any id, any terms, from any state.
rule vtMvARegistrationNeverMovesTheWiring(env e, bytes32 id, DataTypes.Currency c, GenesisMath.Genesis g,
    uint256 thetaMin)
{
    address vaultBefore = ghostMvVault;
    address factoryBefore = ghostMvFactory;
    address keeperBefore = ghostMvKeeper;

    registerCurrency(e, id, c, g, thetaMin);

    assert(ghostMvVault == vaultBefore && ghostMvFactory == factoryBefore && ghostMvKeeper == keeperBefore,
        "a registration moves no vault, factory or keeper");
}
