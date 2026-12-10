// A registration raises the float and the new books by at most what is paid in. Own file: by topic only.

import "MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";

// The core's books a registration writes: the float and the new currency's escrow, hub and two fee books.
definition MV_REGISTRATION_BOOKS(bytes32 id) returns mathint =
    ghostMvAU256 + ghostMvCurrencySU256[id] + ghostMvCurrencyHU256[id] + ghostMvCurrencyQU256[id]
    + ghostMvCurrencyBU256[id];

// --- high_level ---

// MV-HL-73: a registration raises the float and the new currency's books by at most the USDC paid in for it.
// NOTE: The Issuer's stake reaches the core after registerCurrency, through VifiKeeper._pullIssuer, which refuses a
// short pull; read within the registration call alone, the bound fails by exactly that stake.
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
