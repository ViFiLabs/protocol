// navL's marks of the pool position and the parked books at the vpAMM's spot price. Own file: one exact sum.

import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_tokens.spec";

using WaterfallLibNavHarness as _NavSpot;

methods {
    function _NavSpot.navWad() external returns (uint256) envfree;
    function _NavSpot.floatOf() external returns (uint256) envfree;
    function _NavSpot.escrowOf(bytes32) external returns (uint256) envfree;
    function _NavSpot.hubOf(bytes32) external returns (uint256) envfree;
    function _NavSpot.vaultFeeOf(bytes32) external returns (uint256) envfree;
    function _NavSpot.parkedFiatOf(bytes32) external returns (uint256) envfree;
    function _NavSpot.parkedRedemptionOf(bytes32) external returns (uint256) envfree;
    function _NavSpot.isTerminated(bytes32) external returns (bool) envfree;
    function _NavSpot.fiatTokenOf(bytes32) external returns (address) envfree;
    function _NavSpot.redemptionTokenOf(bytes32) external returns (address) envfree;
    function _NavSpot.currencyCount() external returns (uint256) envfree;
    function _NavSpot.currencyAt(uint256) external returns (bytes32) envfree;

    // SAFE: the pool position's two legs answered by any pair, the code's among them
    function CoreLib.reserves(address poolManager, DataTypes.Currency storage c) internal returns (uint256, uint256)
        => navSpotReservesCVL();
    // SAFE: the vpAMM's spot price answered by any value, the code's among them
    function CoreLib.rho(address poolManager, DataTypes.Currency storage c) internal returns (uint256)
        => navSpotRhoCVL();
}

// PROVER: the same integer as the floor's mulDivRoundingCVL, bracketed by products instead of / and %
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    mathint product = numerator * multiplier;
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

// The pool's legs and spot price as the marks read them: one answer each in a rule.
persistent ghost uint256 ghostNavSpotPoolRedemption;

persistent ghost uint256 ghostNavSpotPoolFiat;

persistent ghost uint256 ghostNavSpotRho;

function navSpotReservesCVL() returns (uint256, uint256) {
    return (ghostNavSpotPoolRedemption, ghostNavSpotPoolFiat);
}

function navSpotRhoCVL() returns uint256 {
    return ghostNavSpotRho;
}

// --- high_level ---

// MV-HL-321: the spot-price nav values a lone live currency's pool position and parked books at spot.
// NOTE: Each leg over one divisor, protocol rate plus spot price, floored: a swap that moves the price moves it.
// UNSAFE: the currency has redemption tokens in issue
rule hlMvNavLMarksThePoolAndParkedBooksAtTheSpotPrice() {
    bytes32 id = _NavSpot.currencyAt(0);
    mathint supplyF = ghostWfTokenSupply[_NavSpot.fiatTokenOf(id)];
    mathint supplyR = ghostWfTokenSupply[_NavSpot.redemptionTokenOf(id)];
    require(_NavSpot.currencyCount() == 1 && _NavSpot.fiatTokenOf(id) != 0 && !_NavSpot.isTerminated(id)
        && supplyR > 0, "SCOPE: one live currency on the registry, its redemption supply above zero");

    uint256 navWad = _NavSpot.navWad();

    // read after the call: a nav that returned had a divisor above zero
    mathint rho = ghostNavSpotRho;
    mathint divisor = supplyF * 10^18 / supplyR + rho;
    mathint position = ghostNavSpotPoolRedemption * rho / divisor + ghostNavSpotPoolFiat * 10^18 / divisor;
    mathint parked = _NavSpot.parkedRedemptionOf(id) * rho / divisor + _NavSpot.parkedFiatOf(id) * 10^18 / divisor;
    mathint books = _NavSpot.floatOf() + _NavSpot.vaultFeeOf(id) + _NavSpot.hubOf(id) + _NavSpot.escrowOf(id)
        - supplyR / 10^12;
    assert(navWad == books * 10^12 + position + parked,
        "navL is the float and the live books plus the pool and parked books at the spot price");
}
