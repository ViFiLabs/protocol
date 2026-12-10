// A registration opens with empty fee books and no lock. Own file: by topic only; it could join currency_genesis_books_paid_in.

import "MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";

// MV-UT-56: a registration opens with empty fee books, no lock and no close, the buffer in its escrow.
rule utMvRegistrationOpensWithItsBooksClearAndTheBufferInEscrow(env e, DataTypes.Currency c, GenesisMath.Genesis g,
    uint256 thetaMin)
{
    setupMetaVifiCurrencyGenesisUnzeroed(e);
    bytes32 id = ghostMvGenesisCurrencyId;

    registerCurrency(e, id, c, g, thetaMin);

    assert(ghostMvCurrencyQU256[id] == 0 && ghostMvCurrencyBU256[id] == 0 && ghostMvCurrencyLockedD256[id] == 0
        && !ghostMvCurrencyTerminated[id], "a new currency has no fee, no lock and no close on its books");
    assert(ghostMvCurrencySU256[id] == g.xR / USDC_TO_WAD_MV_CVL() + g.cU / USDC_TO_WAD_MV_CVL()
        && ghostMvCurrencyHU256[id] == 0, "the draw and the whole buffer sit in escrow, none in the hub");
}
