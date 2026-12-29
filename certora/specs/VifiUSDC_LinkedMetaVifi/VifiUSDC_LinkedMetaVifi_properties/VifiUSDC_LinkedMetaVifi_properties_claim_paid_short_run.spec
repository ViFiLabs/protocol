// Entry file for the claim paid short by a venue's rounding, from one start. Own file: that start, mulDiv bracketed.

import "VifiUSDC_LinkedMetaVifi_properties.spec";

// What the one listed venue was given, what it is worth at the claim, and what a deployment must leave idle.
definition UM_SHORT_DEPLOYED() returns mathint = 990000;
definition UM_SHORT_VENUE_VALUE() returns uint256 = 990001;
definition UM_SHORT_IDLE() returns mathint = 10000;

// PROVER: the same integer as the floor's mulDivRoundingCVL, bracketed by products instead of / and %
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    mathint product = numerator * multiplier;
    // the quotient past 256 bits reverts, as the library does
    if (roundingUp ? product > max_uint256 * denominator : product >= (max_uint256 + 1) * denominator) {
        revert("mulDiv overflows 256 bits");
    }
    uint256 result;
    require(roundingUp
        ? (result * denominator >= product && (result - 1) * denominator < product)
        : (result * denominator <= product && (result + 1) * denominator > product),
        "SAFE: binds the quotient, the one integer the two products bracket");
    return result;
}

// AycLib.value adds up the listed venues. The start lists one, and a claim reads the sum only before it pulls.
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return UM_SHORT_VENUE_VALUE();
}

// The adapter pays exactly what it is asked or reverts (BaseAYCAdapter.withdrawExact); the stand-in pays a set amount.
hook Sstore _AycVenueA.lastAsked uint256 asked {
    require(to_mathint(asked) == UM_SHORT_DEPLOYED(), "SCOPE: the claim asks the venue for what the core lacks, 0.99");
}

// The settings as deployed: no fee ever set, no pause and no currency.
function umPinShortSettings() {
    // (config: config.toml vault_epochs.cooldown_seconds, vault_epochs.epoch_length_seconds)
    require(ghostVuCooldown64 == 604800 && ghostVuEpochLength64 == 1209600,
        "SCOPE: a cooldown of 7 days and epochs of 14, as the deployment's config sets");
    require(ghostVuEntryFeeBps16 == 0 && ghostVuExitFeeBps16 == 0 && ghostVuMgmtFeeBps16 == 0
        && ghostVuPerfFeeBps16 == 0 && ghostVuPendingFees256 == 0 && ghostVuFeeDustWad256 == 0 && ghostMvTU256 == 0,
        "SCOPE: no fee set yet, as the constructor leaves them, so none queued and none in the purse");
    // (config: config.toml ayc.ramp.initial_bps, ayc.ramp.step_bps, ayc.ramp.ceiling_bps, ayc.ramp.window)
    require(ghostMvAycRampInitialBps256 == 500 && ghostMvAycRampStepBps256 == 500
        && ghostMvAycRampCeilingBps256 == 4000 && ghostMvAycRampWindow256 == 604800,
        "SCOPE: the limits on a venue's cap at the deployment's config");
    require(ghostMvPausedUntil256 == 0, "SCOPE: no pause ever set");
    require(ghostMvCurrencyIdsLength == 0 && !ghostMvCurrencyTerminated[to_bytes32(0)],
        "SCOPE: no currency registered, so the empty id is not closed");
}

// Epoch 1 paid in full, which moves settlement on to epoch 2, and the caller its only claimant.
function umPinShortClaim(env e) {
    uint64 epoch = 1;
    address holder = e.msg.sender;
    require(ghostVuSettlementEpoch64 == 2 && ghostVuEpochPaid256[epoch] == 1000000,
        "SCOPE: epoch 1 paid in full, so epoch 2 is next to settle");
    require(ghostVuRequested256[epoch][holder] == 10^18 && ghostVuClaimed256[epoch][holder] == 0
        && ghostVuControllerEpochsLength[holder] == 1 && ghostVuControllerEpochsElements[holder][0] == 1
        && ghostVuClaimHead256[holder] == 0,
        "SCOPE: the caller asked all 1e18 shares back in epoch 1, its one request, and has claimed none");
    require(forall address other. other != holder => ghostVuControllerEpochsLength[other] == 0
        && ghostVuRequested256[epoch][other] == 0 && ghostVuClaimed256[epoch][other] == 0,
        "SCOPE: nobody else has ever asked shares back");
    require(ghostMvAU256 == 1000000 && ghostMvAResU256 == 1000000,
        "SCOPE: a dollar of float, all of it reserved for the claim");
}

// The core's first venue, listed at the config's values and given 0.99 before epoch 1 was priced. That pricing marked
// it at 0.99, and it has earned one raw unit since.
function umPinShortVenue(env e) {
    require(ghostMvAycVenuesLength == 1 && ghostMvAycVenuesElements[0] == _AycVenueA && ghostMvAycListed[_AycVenueA]
        && !ghostMvAycListed[_AycVenueB] && !ghostMvAycClosed[_AycVenueA] && !ghostMvAycClosed[_AycVenueB]
        && ghostMvAycExemptionSpent, "SCOPE: one venue listed and open, the core's first");
    require(ghostMvAycMarked256[_AycVenueA] == UM_SHORT_DEPLOYED() && ghostMvAycMarked256[_AycVenueB] == 0,
        "SCOPE: the venue booked at the 0.99 it was given");
    // (config: config.toml ayc.exposure_cap, ayc.max_gain_bps, ayc.max_age, ayc.freeze_window)
    require(ghostMvAycParamsExposureCap256[_AycVenueA] == 500000000000
        && ghostMvAycParamsMaxGainBps256[_AycVenueA] == 2000 && ghostMvAycParamsMaxAge256[_AycVenueA] == 2592000
        && ghostMvAycParamsFreezeWindow256[_AycVenueA] == 604800,
        "SCOPE: the venue's cap, gain ceiling, price age and freeze window at the deployment's config");
    // (config: config.toml ayc.gas.8453, the first venue's row, read_gas and write_gas; ayc.max_gain_rate_bps)
    require(_MetaVifi.ayc.params[_AycVenueA].readGas == 280000 && _MetaVifi.ayc.params[_AycVenueA].writeGas == 690000
        && _MetaVifi.ayc.params[_AycVenueA].maxGainRateBps == 2000,
        "SCOPE: the venue's gas caps and gain rate at the deployment's config");
    require(ghostMvAycCapRaisedAt256[_AycVenueA] >= 1793059190 && ghostMvAycCapRaisedAt256[_AycVenueA] < 1794873590
        && ghostMvAycSilentSince256[_AycVenueA] == 0,
        "SCOPE: listed between the deployment and epoch 1's pricing, and never silent");
    require(_MetaVifi.ayc.roundingBound[_AycVenueA] == 1 && _MetaVifi.ayc.roundingCovered[_AycVenueA]
        && _MetaVifi.ayc.roundingLiability == 1 && _MetaVifi.ayc.roundingReserve == 0
        && _MetaVifi.ayc.pendingGain == 0,
        "SCOPE: the venue's quote rounds by one raw unit, which needs no reserve, and no gain waits for a mark");
    // One raw unit on 0.99 USDC takes about ten minutes at 5% a year.
    require(e.block.timestamp >= ghostVuLastFeeAccrual64 + 600,
        "SCOPE: ten minutes have passed since the pricing, time for the venue to earn one raw unit");
}

// The venue's answers at the claim: it pays 0.99 exactly. That cuts the adapter's cost basis to zero, rounded down, and
// with no basis its value reads zero, so the last raw unit counts as consumed (BaseAYCAdapter.withdrawExact).
function umPinShortVenueAnswers(env e) {
    require(_AycVenueA.stateCount() == 1, "SCOPE: the venue has taken one deposit and paid nothing out");
    require(!_AycVenueA.refusesValuationAt(1) && _AycVenueA.valuationAt(1) == UM_SHORT_VENUE_VALUE()
        && !_AycVenueA.refusesWithdrawableAt(1) && _AycVenueA.withdrawableAt(1) == UM_SHORT_VENUE_VALUE()
        && !_AycVenueA.refusesPrincipalAt(1) && to_mathint(_AycVenueA.principalAt(1)) == UM_SHORT_DEPLOYED()
        && !_AycVenueA.refusesPriceUpdatedAtAt(1) && _AycVenueA.priceUpdatedAtAt(1) == e.block.timestamp,
        "SCOPE: the venue is worth one raw unit over the 0.99 it was given, all of it payable, at a fresh price");
    require(!_AycVenueA.refusesWithdrawAt(1) && to_mathint(_AycVenueA.deliveredAt(1)) == UM_SHORT_DEPLOYED()
        && _AycVenueA.consumedAt(1) == UM_SHORT_VENUE_VALUE(),
        "SCOPE: the venue pays the 0.99 asked and consumes one raw unit more, inside the two an adapter allows");
    require(!_AycVenueA.refusesValuationAt(2) && _AycVenueA.valuationAt(2) == 0,
        "SCOPE: the venue reads zero after the payment");
}

// The token model has five holders of USDC, their balances adding up to its supply. The receiver of the claim must be
// among them, so it is the caller or one other user.
function umPinShortUsdc(env e) {
    address usdc = _MetaVifi.usdc();
    address other = ghostErc20AccountsValues[usdc][4];
    require(ghostErc20AccountsValues[usdc][0] == _MetaVifi && ghostErc20AccountsValues[usdc][1] == _AycVenueA
        && ghostErc20AccountsValues[usdc][2] == _VifiUSDC && ghostErc20AccountsValues[usdc][3] == e.msg.sender,
        "SCOPE: the core, the venue, the vault and the caller are four of the five holders of USDC");
    require(umMintPointIsItsOwnAddress(other) && other != ghostMvKeeper && other != ghostMvFactory,
        "SCOPE: the fifth holder is a user of its own");
    require(ghostERC20Balances128[usdc][_MetaVifi] == UM_SHORT_IDLE()
        && ghostERC20Balances128[usdc][_AycVenueA] == to_mathint(UM_SHORT_VENUE_VALUE())
        && ghostERC20Balances128[usdc][_VifiUSDC] == 0,
        "SCOPE: the core keeps the 1% a deployment must leave idle, the venue holds what it is worth, the vault none");
    require(ghostERC20Balances128[usdc][e.msg.sender] == 0 && ghostERC20Balances128[usdc][other] == 0,
        "SCOPE: the caller put in its only dollar, and the other user holds none");
}

// The scene's valid-state setup word for word, then the start: the vault deployed at Unix 1793059190, one deposit of
// one dollar, all its shares asked back in epoch 1, 0.99 lent to the venue, and epoch 1 priced and paid in full.
override function setupVifiUSDCLinkedMetaVifiValidState(env e) {
    setupVifiUSDCLinkedMetaVifi(e);
    requireVifiUSDCLinkedMetaVifiInvariants(e);
    umPinShortSettings();
    umPinEpochOneAsPriced(e);
    umPinShortClaim(e);
    umPinShortVenue(e);
    umPinShortVenueAnswers(e);
    umPinTheMintPointAddresses(e, e.msg.sender);
    umPinShortUsdc(e);
}

// NOTE: The rule as written, over the setup above; properties.conf takes it from any start. The core's idle USDC, read
// after the venue pays, is a free answer; the call completes only if it covers the claim, as the real 1,000,000 does.
use rule rcUmAClaimCanBePaidShortByAVenuesFriction;
