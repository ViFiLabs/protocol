// A purchase of fiat tokens and their sale back at equal rates. Own file: it runs the two trades without the core.

import "../../shared/math.spec";
import "../../shared/libraries/VARQMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/models/VARQCallback_cvl.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/varq_curve/MetaVifi_varq_round_trip_slice_definitions.spec";

// The pool answers each swap freely, but for one fact of its curve.
override function swapPoolManagerCVL(address pm, address caller, PoolIdLibrary.PoolKey key, Hooks.SwapParams params)
    returns BalanceDeltaLibrary.BalanceDelta {
    return mvTripSwapCVL(pm, caller, key, params);
}

// PROVER: the same integer as the shared mulDivRoundingCVL, bracketed by products instead of / and %
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    return mvTripMulDivCVL(numerator, multiplier, denominator, roundingUp);
}

// --- high_level ---

// MV-HL-103a: with oracle and protocol rates equal, buying fiat tokens and selling them back gains nothing.
// UNSAFE: the OTC desk off, and a purchase under 72 billion USDC.
rule hlMvBuyingFiatAndSellingItBackAtEqualRatesGainsNothing(env e, bytes32 id, uint256 usdc, address recipient,
    bytes data)
{
    setupMvVarqRoundTrip(id);
    requireMvEqualRates(id);
    require(usdc > 0 && usdc < 2^56, "UNSAFE: a purchase under 72 billion USDC");
    address ft = _VarqCurve.fiatTokenOf(id);
    address rt = _VarqCurve.redemptionTokenOf(id);
    mathint rate = ghostOgCvlRate256[_VarqCurve.rateSourceOf(id)][id];
    mathint fiatBefore = ghostERC20TotalSupply256[ft];
    mathint redemptionBefore = ghostERC20TotalSupply256[rt];

    uint256 usdcIn;
    uint256 fiatBought;
    usdcIn, fiatBought = _VarqCurve.expansion(e, id, require_int256(0 - usdc), recipient);
    mathint mintedFiat = ghostERC20TotalSupply256[ft] - fiatBefore;
    mathint minted = ghostERC20TotalSupply256[rt] - redemptionBefore;
    mathint rateAfter = _VarqCurve.protocolRateOf(id);

    uint256 fiatSold;
    uint256 usdcOut;
    fiatSold, usdcOut = _VarqCurve.contraction(e, id, require_int256(0 - fiatBought), data);
    mathint exercised = redemptionBefore + minted - ghostERC20TotalSupply256[rt];
    require(MV_TRIP_ROUNDINGS(fiatBefore, redemptionBefore, mintedFiat, minted, rate, rateAfter, exercised)
        => exercised < minted + MV_TRIP_UNIT(),
        "SAFE: by arithmetic on the roundings above, the exit redeems under one raw unit more than the mint");

    assert(usdcOut <= usdcIn, "the caller gets back at most the USDC it spent");
}

// --- reachability ---

// MV-RC-285: at equal rates, a caller can buy fiat tokens and sell them back.
rule rcMvACallerBuysFiatAndSellsItBackAtEqualRates(env e, bytes32 id, address recipient, bytes data) {
    setupMvVarqRoundTrip(id);
    requireMvEqualRates(id);
    require(ghostERC20TotalSupply256[_VarqCurve.fiatTokenOf(id)] == 66450000000000000000000000
        && ghostERC20TotalSupply256[_VarqCurve.redemptionTokenOf(id)] == 50000000000000000000000
        && ghostOgCvlRate256[_VarqCurve.rateSourceOf(id)][id] == 1329000000000000000000,
        "SCOPE: the supplies and the rate a registration leaves");
    require(_VarqCurve.gammaOf(id) == 2000000000000000, "UNSAFE: only the client's 20 bps swap fee is checked");

    uint256 usdcIn;
    uint256 fiatBought;
    usdcIn, fiatBought = _VarqCurve.expansion(e, id, -1000000000, recipient);

    uint256 fiatSold;
    uint256 usdcOut;
    fiatSold, usdcOut = _VarqCurve.contraction(e, id, require_int256(0 - fiatBought), data);

    require(ghostMvTripPaid == 65019314482920898858787 && ghostMvTripCharged == 65019314416470898860117,
        "TRUSTED: v4 pays and charges the fiat tokens its curve gives on the pool a registration opens");
    satisfy(usdcIn == 1000000000 && usdcOut == 996003999, "both trades return, with the USDC the code computes");
}
