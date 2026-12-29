// The protocol can register a currency on the free id, from one pinned start. Own file: its own cuts and that start.

import "MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_reachability_cuts.spec";
import "../setup/currency/MetaVifi_currency_second_registration_point_definitions.spec";

// ==================== Definitions ====================

// The venues' value: zero, as the start lists no venue.
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return 0;
}

// What NGN adds to the vault's spot value, its pool position and parked tokens at the start's own figures.
override function libNavRowKeyedCVL(bytes32 id, bool atExitValue) returns mathint {
    require(!atExitValue && id == ghostMvCurrencyIdOne,
        "SCOPE: a registration reads the spot value alone, while NGN is the only currency listed");
    return (ghostMvCurrencyQU256[id] + ghostMvCurrencyHU256[id] + libHeadroomKeyedCVL(id)) * USDC_TO_WAD_MV_CVL()
        + MV_SECOND_REGISTRATION_NGN_POSITION() + MV_SECOND_REGISTRATION_NGN_PARKED();
}

// ==================== Properties ====================

// MV-RC-02: the protocol can register a currency on the free id.
rule rcMvTheCoreCanRegisterACurrencyOnTheFreeId(env e, DataTypes.Currency c, GenesisMath.Genesis g,
    uint256 thetaMin)
{
    setupMvSecondRegistration(e, ghostMvGenesisCurrencyId, c, g, thetaMin);
    registerCurrency(e, ghostMvGenesisCurrencyId, c, g, thetaMin);
    mvSecondRegistrationMintAsCharged(ghostMvGenesisCurrencyId);
    satisfy(true, "a registration of the free id succeeds");
}
