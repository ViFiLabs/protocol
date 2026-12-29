// What a currency registration leaves alone. Own file: no setup, the one call the core's parametric rules leave out.

import "MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/currency/MetaVifi_currency_multi_cut_books.spec";
import "../setup/venues/MetaVifi_venue_gas_and_rounding_books.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";

// --- variable_transitions ---

// MV-VT-76: a registration changes no pause, cosign, defend, clock, venue, ramp, desk price or desk floor.
// NOTE: No setup and no premise beyond the scene's pinned ids and venues, and the new currency is included.
rule vtMvARegistrationChangesNoPauseClockVenueRecordOrDeskPrice(env e, bytes32 id, DataTypes.Currency c,
    GenesisMath.Genesis g, uint256 thetaMin, bytes32 any, address venue, mathint i)
{
    mathint paused = ghostMvPausedUntil256;
    mathint pausedCopy = ghostMvPausedUntilOfZero256;
    mathint pausedOf = ghostMvPausedUntilOf256[any];
    mathint cosigned = ghostMvCosignedAtOf256[any];
    mathint defendSpent = ghostMvDefendSpentOf256[any];
    mathint defendStart = ghostMvDefendWindowStartOf256[any];
    mathint forwardPrice = ghostMvOtcPremiumLimit128[any];
    mathint reversePrice = ghostMvOtcPRev128[any];
    mathint fiatFloor = ghostMvOtcFloorZF128[any];
    mathint redemptionFloor = ghostMvOtcFloorZR128[any];
    mathint rentIndex = ghostMvRentPerShare256[any];

    mathint breachedAt = ghostMvThetaClockBreachedAt40[any];
    mathint since = ghostMvThetaClockSince40[any];
    mathint heldSince = ghostMvThetaClockHeldSince40[any];
    mathint belowFor = ghostMvThetaClockBelowFor40[any];
    mathint pausedFor = ghostMvThetaClockPausedFor40[any];
    mathint pauseStartedAt = ghostMvThetaClockPauseStartedAt40[any];
    bool below = ghostMvThetaClockBelow[any];
    mathint retiredBreach = ghostMvRetiredThetaBreachedAtOf256;
    mathint retiredPausedFor = ghostMvPausedForOf256;
    mathint retiredPauseStart = ghostMvPauseStartedAtOf256;

    mathint venues = ghostMvAycVenuesLength;
    address venueAt = ghostMvAycVenuesElements[i];
    bool listed = ghostMvAycListed[venue];
    bool closed = ghostMvAycClosed[venue];
    mathint cap = ghostMvAycParamsExposureCap256[venue];
    mathint maxGain = ghostMvAycParamsMaxGainBps256[venue];
    mathint maxAge = ghostMvAycParamsMaxAge256[venue];
    mathint freeze = ghostMvAycParamsFreezeWindow256[venue];
    mathint silentSince = ghostMvAycSilentSince256[venue];
    mathint raisedAt = ghostMvAycCapRaisedAt256[venue];
    mathint watermark = ghostMvAycMarked256[venue];
    bool exemptionSpent = ghostMvAycExemptionSpent;
    mathint rampInitial = ghostMvAycRampInitialBps256;
    mathint rampStep = ghostMvAycRampStepBps256;
    mathint rampCeiling = ghostMvAycRampCeilingBps256;
    mathint rampWindow = ghostMvAycRampWindow256;
    mathint readGas = ghostMvAycParamsReadGas256[venue];
    mathint writeGas = ghostMvAycParamsWriteGas256[venue];
    mathint maxGainRate = ghostMvAycParamsMaxGainRateBps256[venue];
    mathint roundingBound = ghostMvAycRoundingBound256[venue];
    bool roundingCovered = ghostMvAycRoundingCovered[venue];
    mathint roundingLiability = ghostMvAycRoundingLiability256;
    mathint roundingReserve = ghostMvAycRoundingReserve256;
    mathint pendingGain = ghostMvAycPendingGain256;

    registerCurrency(e, id, c, g, thetaMin);

    assert(ghostMvPausedUntil256 == paused && ghostMvPausedUntilOfZero256 == pausedCopy
        && ghostMvPausedUntilOf256[any] == pausedOf && ghostMvCosignedAtOf256[any] == cosigned
        && ghostMvDefendSpentOf256[any] == defendSpent && ghostMvDefendWindowStartOf256[any] == defendStart
        && ghostMvOtcPremiumLimit128[any] == forwardPrice && ghostMvOtcPRev128[any] == reversePrice
        && ghostMvOtcFloorZF128[any] == fiatFloor && ghostMvOtcFloorZR128[any] == redemptionFloor
        && ghostMvRentPerShare256[any] == rentIndex,
        "a registration moves no pause, cosign, defend record, desk price or floor, or rent index");
    assert(ghostMvThetaClockBreachedAt40[any] == breachedAt && ghostMvThetaClockSince40[any] == since
        && ghostMvThetaClockHeldSince40[any] == heldSince && ghostMvThetaClockBelowFor40[any] == belowFor
        && ghostMvThetaClockPausedFor40[any] == pausedFor
        && ghostMvThetaClockPauseStartedAt40[any] == pauseStartedAt && ghostMvThetaClockBelow[any] == below
        && ghostMvRetiredThetaBreachedAtOf256 == retiredBreach && ghostMvPausedForOf256 == retiredPausedFor
        && ghostMvPauseStartedAtOf256 == retiredPauseStart,
        "a registration moves no theta clock and none of its retired records");
    assert(ghostMvAycVenuesLength == venues && ghostMvAycVenuesElements[i] == venueAt
        && ghostMvAycListed[venue] == listed && ghostMvAycClosed[venue] == closed
        && ghostMvAycParamsExposureCap256[venue] == cap && ghostMvAycParamsMaxGainBps256[venue] == maxGain
        && ghostMvAycParamsMaxAge256[venue] == maxAge && ghostMvAycParamsFreezeWindow256[venue] == freeze
        && ghostMvAycSilentSince256[venue] == silentSince && ghostMvAycCapRaisedAt256[venue] == raisedAt
        && ghostMvAycMarked256[venue] == watermark && ghostMvAycExemptionSpent == exemptionSpent
        && ghostMvAycRampInitialBps256 == rampInitial && ghostMvAycRampStepBps256 == rampStep
        && ghostMvAycRampCeilingBps256 == rampCeiling && ghostMvAycRampWindow256 == rampWindow,
        "a registration moves no venue record, no watermark and no part of the exposure ramp");
    assert(ghostMvAycParamsReadGas256[venue] == readGas && ghostMvAycParamsWriteGas256[venue] == writeGas
        && ghostMvAycRoundingBound256[venue] == roundingBound && ghostMvAycRoundingCovered[venue] == roundingCovered
        && ghostMvAycRoundingLiability256 == roundingLiability && ghostMvAycRoundingReserve256 == roundingReserve
        && ghostMvAycPendingGain256 == pendingGain && ghostMvAycParamsMaxGainRateBps256[venue] == maxGainRate,
        "a registration moves no venue gas or gain rate cap, no rounding record and no pending venue gain");
}

// MV-VT-77: a new currency opens live with no claim rate; no other currency's books move.
// NOTE: The reservation and the manager purse stay too. No setup and no premise beyond the scene's pinned ids, so the
// first registration ever is included.
rule vtMvARegistrationMovesNoOtherCurrencysBooks(env e, bytes32 id, DataTypes.Currency c, GenesisMath.Genesis g,
    uint256 thetaMin, bytes32 other)
{
    mathint reserved = ghostMvAResU256;
    mathint purse = ghostMvTU256;
    mathint escrow = ghostMvCurrencySU256[other];
    mathint hub = ghostMvCurrencyHU256[other];
    mathint vaultFees = ghostMvCurrencyQU256[other];
    mathint rent = ghostMvCurrencyBU256[other];
    mathint escrowCut = ghostMvCurrencySLossU256[other];
    mathint rentCut = ghostMvCurrencyBLossU256[other];
    mathint pooled = ghostMvCurrencyXR256[other];
    mathint parkedRedemption = ghostMvCurrencyZR256[other];
    mathint parkedFiat = ghostMvCurrencyZF256[other];
    mathint claimRate = ghostMvCurrencyLockedD256[other];
    bool terminated = ghostMvCurrencyTerminated[other];

    registerCurrency(e, id, c, g, thetaMin);

    assert(ghostMvAResU256 == reserved && ghostMvTU256 == purse,
        "a registration moves neither the reservation nor the manager purse");
    assert(other != id => ghostMvCurrencySU256[other] == escrow && ghostMvCurrencyHU256[other] == hub
        && ghostMvCurrencyQU256[other] == vaultFees && ghostMvCurrencyBU256[other] == rent
        && ghostMvCurrencySLossU256[other] == escrowCut && ghostMvCurrencyBLossU256[other] == rentCut
        && ghostMvCurrencyXR256[other] == pooled && ghostMvCurrencyZR256[other] == parkedRedemption
        && ghostMvCurrencyZF256[other] == parkedFiat && ghostMvCurrencyLockedD256[other] == claimRate
        && ghostMvCurrencyTerminated[other] == terminated,
        "a registration moves no other currency's books, claim rate or termination");
    assert(!ghostMvCurrencyTerminated[id] && ghostMvCurrencyLockedD256[id] == 0,
        "the new currency opens live and with no claim rate");
}
