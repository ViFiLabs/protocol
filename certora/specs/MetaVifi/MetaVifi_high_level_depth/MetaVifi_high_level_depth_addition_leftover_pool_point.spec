// A depth addition on a pool everyone has left, from one real start. Own file: its first rule is expected to fail.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";
import "../setup/currency/MetaVifi_leftover_pool_point_definitions.spec";
import "../setup/core/MetaVifi_real_whole_start_definitions.spec";

// PROVER: the same integer as the shared mulDivRoundingCVL, bracketed by products instead of / and %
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

// --- high_level ---

// MV-HL-252c: once the pool shows no redemption tokens, a depth addition pools nothing.
// UNSAFE: one currency after its last holder has left, and one addition of 1,000 USDC; we lose other starts
rule hlMvADepthAdditionPoolsNothingOnceTheRedemptionLegIsGone(env e, bytes32 id, uint256 usdcFromHub) {
    setupMvLeftoverPool(e, id, usdcFromHub);
    mvRealWholeStart(false);
    address pm = _MetaVifi.poolManager();
    bytes32 pid = mvLeftoverPoolId();

    uint256 rPooled;
    uint256 fPooled;
    rPooled, fPooled = _MetaVifi.addDepth(e, id, usdcFromHub);
    mvLeftoverPoolAnswers(rPooled, fPooled);

    assert(rPooled == 0 && fPooled == 0 && ghostPoolManagerLiquidity128[pm][pid] == MV_LEFTOVER_LIQUIDITY()
        && ghostPoolManagerPositionLiquidity128[pm][pid][mvLeftoverPosition()] == MV_LEFTOVER_LIQUIDITY(),
        "a depth addition on a drained pool pools nothing and leaves its liquidity as it was");
}

// --- reachability ---

// MV-RC-63c: a depth addition can refill a drained pool at the price its last exit left.
// UNSAFE: one currency after its last holder has left, and one addition of 1,000 USDC; we lose other starts
rule rcMvADepthAdditionCanRefillADrainedPoolAtItsOldPrice(env e, bytes32 id, uint256 usdcFromHub) {
    setupMvLeftoverPool(e, id, usdcFromHub);
    mvRealWholeStart(false);
    require(e.block.number == 54646926, "SCOPE: the deployment chain's newest block at the addition's second");
    DataTypes.OtcSnapshot w = _MetaVifi.otcSnapshot(e, id);
    require(to_mathint(w.blockLow) == 54344526 && to_mathint(w.sBlock) == 1395449999999999999999
        && to_mathint(w.mark) == 1395449999999999999999 && to_mathint(w.markTime) == 1795478400,
        "SCOPE: the desk's last record is the one exit's, a week earlier, at the street price before it");
    address pm = _MetaVifi.poolManager();
    bytes32 pid = mvLeftoverPoolId();

    uint256 rPooled;
    uint256 fPooled;
    rPooled, fPooled = _MetaVifi.addDepth(e, id, usdcFromHub);
    mvLeftoverPoolAnswers(rPooled, fPooled);

    satisfy(to_mathint(rPooled) == MV_LEFTOVER_REDEMPTION_POOLED() && to_mathint(fPooled) == MV_LEFTOVER_FIAT_POOLED()
        && ghostPoolManagerLiquidity128[pm][pid] == MV_LEFTOVER_LIQUIDITY() + MV_LEFTOVER_LIQUIDITY_ADDED()
        && ghostPoolManagerSqrtPriceX96[pm][pid] == 804970236314837859267374100392
        && ghostMvOneCurrencyHU256 == 39115966321 && ghostMvOneCurrencySU256 == 51000000001
        && ghostMvOneCurrencyZF256 == 1225771295309769365429379 && ghostMvOneCurrencyZR256 == 0,
        "1,000 redemption tokens and 103,228.70 fiat tokens enter the pool at the old price of 103.23");
}
