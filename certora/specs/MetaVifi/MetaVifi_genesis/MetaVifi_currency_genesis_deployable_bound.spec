// A registration past the deployable float is refused. Own file: one venue value for the whole rule, its own override.

import "MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";

// The venues' value the impairment read takes, one answer for the whole rule.
persistent ghost uint128 ghostMvGenesisVenueValue128;

// SAFE: the rule and the call read the venues' value in one state
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return ghostMvGenesisVenueValue128;
}

// The vpAMM position, parked books and exit value the NAV read takes, one answer per currency for the whole rule.
persistent ghost mapping(bytes32 => uint128) ghostMvGenesisNavPosition128;
persistent ghost mapping(bytes32 => uint128) ghostMvGenesisNavParked128;
persistent ghost mapping(bytes32 => uint256) ghostMvGenesisNavExitOwed256;

// SAFE: the rule and the call read each currency's vpAMM position, parked books and exit value in one state
override function libNavRowKeyedCVL(bytes32 id, bool atExitValue) returns mathint {
    if (atExitValue) {
        mathint assets = (ghostMvCurrencySU256[id] + ghostMvCurrencyHU256[id] + ghostMvCurrencyQU256[id])
            * USDC_TO_WAD_MV_CVL();
        return assets > to_mathint(ghostMvGenesisNavExitOwed256[id]) ? assets - ghostMvGenesisNavExitOwed256[id] : 0;
    }
    return (ghostMvCurrencyQU256[id] + ghostMvCurrencyHU256[id] + libHeadroomKeyedCVL(id)) * USDC_TO_WAD_MV_CVL()
        + ghostMvGenesisNavPosition128[id] + ghostMvGenesisNavParked128[id];
}

// --- high_level ---

// MV-HL-53: a second currency's registration that commits more than the deployable float is refused.
// UNSAFE: one currency is registered at the start; we lose the first registration and those past the second
rule hlMvARegistrationPastTheDeployableFloatIsRefused(env e, DataTypes.Currency c, GenesisMath.Genesis g,
    uint256 thetaMin)
{
    setupMetaVifiCurrencyGenesisUnzeroed(e);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    mathint ceiling = ghostMvAU256 > residual ? ghostMvAU256 - residual : 0;
    mathint unreserved = ceiling > ghostMvAResU256 ? ceiling - ghostMvAResU256 : 0;
    mathint bufferFloor = _MetaVifi.navL(e) / BUFFER_FLOOR_DIVISOR_MV_CVL();
    mathint deployable = unreserved > bufferFloor ? unreserved - bufferFloor : 0;
    mathint committed = g.xR / USDC_TO_WAD_MV_CVL() + g.cU / USDC_TO_WAD_MV_CVL() - issuerUsdcGenesisCVL(c.provision);

    registerCurrency@withrevert(e, ghostMvGenesisCurrencyId, c, g, thetaMin);

    assert(committed > deployable => lastReverted, "the door refuses what the loss, reservations and buffer leave out");
}
