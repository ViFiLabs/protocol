// The protocol can register a currency on the free id. Own file: its own reachability cuts.

import "MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_reachability_cuts.spec";

// MV-RC-02: the protocol can register a currency on the free id.
rule rcMvTheCoreCanRegisterACurrencyOnTheFreeId(env e, DataTypes.Currency c, GenesisMath.Genesis g,
    uint256 thetaMin)
{
    setupMetaVifiCurrencyGenesisUnzeroed(e);
    requireInvariant thetaFloorIsPositiveForAnyId();
    registerCurrency(e, ghostMvGenesisCurrencyId, c, g, thetaMin);
    satisfy(true, "a registration of the free id succeeds");
}
