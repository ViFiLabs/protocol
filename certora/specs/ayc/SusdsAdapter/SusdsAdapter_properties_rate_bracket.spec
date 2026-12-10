// A deposit raises the sUSDS position's value by at least its USDC less the premium bound. Own file: its own quote and value overrides.

import "setup/SusdsAdapter_base.spec";
import "setup/SusdsAdapter_properties_rate_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupSusdsAdapterModels() {
    setupSusdsAdapterRateNeighbours();
}

// PROVER: the model's quote with each way's division bracketed by its two products instead of /, the same integer
override function quotePSM3RateCVL(env e, address asset, address quoteAsset, uint256 amount, bool roundUp)
    returns uint256
{
    mathint rate = ghostPSM3RateAt[e.block.timestamp];
    bool toSusds = asset == ghostPSM3RateUsdc && quoteAsset == ghostPSM3RateSusds;
    bool fromSusds = asset == ghostPSM3RateSusds && quoteAsset == ghostPSM3RateUsdc;
    if (!toSusds && !fromSusds) {
        revert("PSM3/invalid-asset");
    }
    if (toSusds && amount * PSM3_RATE_RAY() > max_uint256) {
        revert("the conversion to sUSDS overflows");
    }
    if (!toSusds && amount * rate > max_uint256) {
        revert("the conversion from sUSDS overflows");
    }
    // to sUSDS amount * RAY over the rate, then 12 decimals; from sUSDS amount * rate over RAY * 1e12 at once
    mathint product = toSusds ? amount * PSM3_RATE_RAY() : amount * rate;
    mathint divisor = toSusds ? rate : PSM3_RATE_RAY() * 1000000000000;
    mathint ratio;
    require(roundUp
        ? (ratio * divisor >= product && (ratio - 1) * divisor < product)
        : (ratio * divisor <= product && (ratio + 1) * divisor > product),
        "SAFE: binds the quotient, the one integer the two products bracket");
    mathint quote = toSusds ? ratio * 1000000000000 : ratio;
    if (quote > max_uint256) {
        revert("the quote overflows");
    }
    return require_uint256(quote);
}

// PROVER: the same value, its two floors (over RAY, then over 1e12) bracketed in one step by two products instead of /
override function grossValueOfTheAdaptersSusds(env e) returns mathint {
    mathint held = ghostERC20Balances128[SUSDS_AY_CVL()][_SusdsAdapter];
    mathint product = held * ghostPSM3RateAt[e.block.timestamp];
    mathint value;
    require(value * PSM3_RATE_RAY() * 1000000000000 <= product
        && (value + 1) * PSM3_RATE_RAY() * 1000000000000 > product,
        "SAFE: binds the floor, the one integer the two products bracket");
    return held == 0 ? 0 : value;
}

// --- unit_tests ---

// SA-UT-11: a deposit raises the sUSDS position's value by at least its USDC less the premium bound.
// NOTE: At free values, with PSM3's quote and the value's floors bracketed by products that bind the same integers.
rule utAySusdsADepositRaisesTheValueByItsUsdcLessThePremiumBound(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);
    mathint premium = _SusdsAdapter.getMaxPremiumBps();
    mathint grossBefore = grossValueOfTheAdaptersSusds(e);

    _SusdsAdapter.deposit(e, usdcIn);
    mathint grossAfter = grossValueOfTheAdaptersSusds(e);

    assert(grossAfter >= grossBefore + usdcIn * BPS_AY_CVL() / (BPS_AY_CVL() + premium),
        "what the deposit buys is worth at least the floor it asked of PSM3, at par or above");
}
