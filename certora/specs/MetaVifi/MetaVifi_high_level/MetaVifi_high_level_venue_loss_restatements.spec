// A contraction's headroom and books rules restated for the venue loss on a payout. Own file: new rules only, so
// the old files and their runs keep their closures; the old rules stay in them.

import "MetaVifi_high_level.spec";
import "../setup/venues/MetaVifi_venue_loss_past_float.spec";

// --- high_level ---

// MV-HL-04e: a contraction lowers headroom by at most the venue loss past the free float.
// NOTE: MV-HL-04 restated: the code books a payout's venue loss past the free float against the live escrow.
rule hlMvContractionLowersHeadroomByAtMostTheVenueLossPastTheFloat(env e, bytes32 id, int256 amount,
    address recipient, bytes data)
{
    setupMetaVifiValidState(e);
    setupMvVenueLossRecord();

    mathint headroomBefore = MV_HEADROOM();

    _MetaVifi.contraction(e, id, amount, recipient, data);

    mathint headroomAfter = MV_HEADROOM();
    assert(headroomAfter >= headroomBefore - MV_VENUE_LOSS_PAST_FLOAT(),
        "an exit takes from the vault's headroom no more than the venue loss the free float leaves");
}

// MV-HL-04f: with the desk off, a contraction costs headroom only venue loss past the float.
// NOTE: MV-HL-04c restated: the code books a payout's venue loss past the free float against the live escrow.
rule hlMvContractionWithTheDeskOffLowersHeadroomByAtMostTheVenueLossPastTheFloat(env e, bytes32 id, int256 amount,
    address recipient, bytes data)
{
    setupMetaVifiValidState(e);
    setupMvVenueLossRecord();
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the OTC desk off, so the exit takes no reverse fill");

    mathint headroomBefore = MV_HEADROOM();

    _MetaVifi.contraction(e, id, amount, recipient, data);

    mathint headroomAfter = MV_HEADROOM();
    assert(headroomAfter >= headroomBefore - MV_VENUE_LOSS_PAST_FLOAT(),
        "an exit takes from the vault's headroom no more than the venue loss the free float leaves");
}

// MV-HL-04g: with the desk on, a contraction costs headroom only venue loss past the float.
// NOTE: MV-HL-04d restated: the code books a payout's venue loss past the free float against the live escrow.
rule hlMvContractionWithTheDeskOnLowersHeadroomByAtMostTheVenueLossPastTheFloat(env e, bytes32 id, int256 amount,
    address recipient, bytes data)
{
    setupMetaVifiValidState(e);
    setupMvVenueLossRecord();
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    require(ghostMvOneOtcPremiumLimit128 != 0 || ghostMvOneOtcPRev128 != 0,
        "SCOPE: the OTC desk on, so the exit may take a reverse fill");

    mathint headroomBefore = MV_HEADROOM();

    _MetaVifi.contraction(e, id, amount, recipient, data);

    mathint headroomAfter = MV_HEADROOM();
    assert(headroomAfter >= headroomBefore - MV_VENUE_LOSS_PAST_FLOAT(),
        "an exit takes from the vault's headroom no more than the venue loss the free float leaves");
}

// MV-HL-195c: past its payout, a contraction costs the books only venue loss past the free float.
// NOTE: MV-HL-195 restated: the code books a payout's venue loss past the free float against the live hub, vault
// fee book and escrow; the fee is read apart only when that loss is zero, as a cut of the fee book hides in it.
rule hlMvContractionPaysOutOfTheBooksAndAtMostTheVenueLossPastTheFloat(env e, bytes32 id, int256 amount,
    address recipient, bytes data)
{
    setupMetaVifiValidState(e);
    setupMvVenueLossRecord();

    mathint gamma = ghostMvOneCurrencyGamma256;
    mathint escrowAndHubBefore = ghostMvOneCurrencySU256 + ghostMvOneCurrencyHU256;
    mathint feeBooksBefore = ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256;

    uint256 ftIn;
    uint256 usdcOut;
    ftIn, usdcOut = _MetaVifi.contraction(e, id, amount, recipient, data);

    mathint grossOut = escrowAndHubBefore - (ghostMvOneCurrencySU256 + ghostMvOneCurrencyHU256);
    mathint fee = ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256 - feeBooksBefore;
    mathint lossPastFloat = MV_VENUE_LOSS_PAST_FLOAT();

    assert(grossOut - fee >= to_mathint(usdcOut) && grossOut - fee <= usdcOut + lossPastFloat,
        "the books fall by the dollars the caller is paid and at most the venue loss the free float leaves");
    assert(lossPastFloat == 0 => fee * WAD_MV_CVL() >= grossOut * gamma,
        "with no such loss, the fee on the dollars that leave is never rounded down");
}
