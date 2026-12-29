// A registration's books: it opens with empty fee books and no lock, takes its draw and buffer from the float, and
// raises the books by at most what is paid in. Own file: the genesis scene's registration books.

import "MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";

// The core's books a registration writes: the float and the new currency's escrow, hub and two fee books.
definition MV_REGISTRATION_BOOKS(bytes32 id) returns mathint =
    ghostMvAU256 + ghostMvCurrencySU256[id] + ghostMvCurrencyHU256[id] + ghostMvCurrencyQU256[id]
    + ghostMvCurrencyBU256[id];

// --- high_level ---

// MV-HL-192: a second currency opens with no fees, lock or close, its buffer in escrow.
// UNSAFE: one currency is registered at the start; we lose the first registration and those past the second
rule hlMvRegistrationOpensWithItsBooksClearAndTheBufferInEscrow(env e, DataTypes.Currency c, GenesisMath.Genesis g,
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

// --- high_level ---

// MV-HL-11: a second registration costs the float exactly mint draw plus buffer, less the Issuer's stake.
// UNSAFE: one currency is registered at the start; we lose the first registration and those past the second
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

// MV-HL-73: registering a second currency adds to float and books at most the USDC paid in.
// NOTE: The Issuer's stake reaches the core after registerCurrency, through VifiKeeper._pullIssuer, which refuses a
// short pull; read within the registration call alone, the bound fails by exactly that stake.
// UNSAFE: one currency is registered at the start; we lose the first registration and those past the second
rule hlMvRegistrationRaisesTheBooksByNoMoreThanTheUsdcPaidIn(env e, DataTypes.Currency c, GenesisMath.Genesis g,
    uint256 thetaMin, uint256 pulled)
{
    setupMetaVifiCurrencyGenesisUnzeroed(e);
    bytes32 id = ghostMvGenesisCurrencyId;
    address usdc = _MetaVifi.usdc();
    mathint booksBefore = MV_REGISTRATION_BOOKS(id);
    mathint usdcBefore = ghostERC20Balances128[usdc][_MetaVifi];
    require(to_mathint(pulled) >= issuerUsdcGenesisCVL(c.provision),
        "TRUSTED: VifiKeeper._pullIssuer then brings at least the Issuer's stake to the core, or reverts");

    registerCurrency(e, id, c, g, thetaMin);

    mathint usdcPaidIn = ghostERC20Balances128[usdc][_MetaVifi] - usdcBefore + pulled;
    assert(MV_REGISTRATION_BOOKS(id) - booksBefore <= usdcPaidIn,
        "the float and the new currency's books grow only by dollars that reach the core");
}
