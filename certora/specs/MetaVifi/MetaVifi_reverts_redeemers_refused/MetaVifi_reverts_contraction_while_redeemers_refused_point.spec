// An exit while the vault makes its own redeemers wait, from one real start. Own file: its rule is expected to fail.

import "../setup/currency/MetaVifi_refused_redeemers_point_definitions.spec";
import "../setup/currency/MetaVifi_refused_redeemers_cuts.spec";
import "../setup/core/MetaVifi_real_unread_limits_definitions.spec";

// ==================== Definitions ====================

// SCOPE: the venue's value after it lost half of its 405,000 USDC, the same at every read
override function libWaterfallVenueValueCVL() returns uint256 {
    return 202500000000;
}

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

// ==================== Properties ====================

// MV-RV-157b: from one real start, an exit pays nothing while the vault refuses its redeemers.
// UNSAFE: one vault after one unmarked venue loss, and one exit that pays 998 USDC; we lose other starts
rule rvMvAnExitPaysNothingWhileTheVaultRefusesItsRedeemersFromOneStart(env e, bytes32 id, address recipient,
    bytes data) {
    setupMvRefusedRedeemers(e, id, recipient, data);
    mvRefusedVenueApart();
    mvRealFiatHolders();
    mvRealUnreadLimits();
    mvRealCoreOffPrecompiles();
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas)
    require(_MetaVifi.ayc.params[ghostMvVenueOne].readGas == 280000
        // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas)
        && _MetaVifi.ayc.params[ghostMvVenueOne].writeGas == 690000
        // (config: config.toml ayc.max_gain_rate_bps)
        && _MetaVifi.ayc.params[ghostMvVenueOne].maxGainRateBps == 2000,
        "SCOPE: the venue's gas caps and gain rate at the deployment's config");
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    uint256 ftIn;
    uint256 usdcOut;
    ftIn, usdcOut = _MetaVifi.contraction(e, id, require_int256(MV_REFUSED_USDC_OUT()), recipient, data);
    mvRefusedExitAnswers(e);

    assert(backing < reserved => usdcOut == 0, "no contraction pays while the vault refuses its redeemers");
}

// MV-RC-74d: an exit can be paid 998 USDC while the vault's redeemers wait for 199,500 USDC.
// UNSAFE: one vault after one unmarked venue loss, and one exit that pays 998 USDC; we lose other starts
rule rcMvAnExitCanBePaidWhileTheRedeemersWait(env e, bytes32 id, address recipient, bytes data) {
    setupMvRefusedRedeemers(e, id, recipient, data);
    mvRefusedVenueApart();
    mvRealFiatHolders();
    mvRealUnreadLimits();
    mvRealCoreOffPrecompiles();
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas)
    require(_MetaVifi.ayc.params[ghostMvVenueOne].readGas == 280000
        // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas)
        && _MetaVifi.ayc.params[ghostMvVenueOne].writeGas == 690000
        // (config: config.toml ayc.max_gain_rate_bps)
        && _MetaVifi.ayc.params[ghostMvVenueOne].maxGainRateBps == 2000,
        "SCOPE: the venue's gas caps and gain rate at the deployment's config");
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    uint256 ftIn;
    uint256 usdcOut;
    ftIn, usdcOut = _MetaVifi.contraction(e, id, require_int256(MV_REFUSED_USDC_OUT()), recipient, data);
    mvRefusedExitAnswers(e);

    satisfy(to_mathint(reserved) == MV_REFUSED_RESERVED() && to_mathint(backing) == MV_REFUSED_BACKING() && !lossMarked
        && to_mathint(ftIn) == MV_REFUSED_FIAT_IN() && to_mathint(usdcOut) == MV_REFUSED_USDC_OUT()
        && ghostERC20Balances128[_MetaVifi.usdc()][recipient] == MV_REFUSED_USDC_OUT()
        && ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 5102000000,
        "the exit takes 998 of the 6,100 idle USDC while 106,000 USDC stands behind 199,500 owed to redeemers");
}
