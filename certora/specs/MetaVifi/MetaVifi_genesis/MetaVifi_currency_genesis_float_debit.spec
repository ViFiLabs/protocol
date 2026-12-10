// A registration's draw and buffer come from the float. Own file: by topic only; it could join currency_genesis_books_paid_in.

import "MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";

// --- high_level ---

// MV-HL-11: a registration takes from the float exactly its mint draw and buffer, less the Issuer's stake.
rule hlMvRegistrationTakesTheDrawAndBufferLessTheIssuersStakeFromTheFloat(env e, DataTypes.Currency c,
    GenesisMath.Genesis g, uint256 thetaMin)
{
    setupMetaVifiCurrencyGenesisUnzeroed(e);

    mathint floatBefore = ghostMvAU256;
    mathint stake = issuerUsdcGenesisCVL(c.provision);

    registerCurrency(e, ghostMvGenesisCurrencyId, c, g, thetaMin);

    assert(ghostMvAU256 == floatBefore - (g.xR / USDC_TO_WAD_MV_CVL() + g.cU / USDC_TO_WAD_MV_CVL() - stake),
        "the float pays the draw and the buffer but not the Issuer's stake");
}
