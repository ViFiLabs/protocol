// Nav can read a live currency with redemption tokens in issue at nonzero price. Own file: mulDiv bracketed by its two products.

import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_tokens.spec";

using WaterfallLibNavHarness as _NavSlice;

methods {
    function _NavSlice.navWad() external returns (uint256) envfree;
    function _NavSlice.floatOf() external returns (uint256) envfree;
    function _NavSlice.escrowOf(bytes32) external returns (uint256) envfree;
    function _NavSlice.hubOf(bytes32) external returns (uint256) envfree;
    function _NavSlice.vaultFeeOf(bytes32) external returns (uint256) envfree;
    function _NavSlice.parkedFiatOf(bytes32) external returns (uint256) envfree;
    function _NavSlice.parkedRedemptionOf(bytes32) external returns (uint256) envfree;
    function _NavSlice.positionRedemptionOf(bytes32) external returns (uint256) envfree;
    function _NavSlice.isTerminated(bytes32) external returns (bool) envfree;
    function _NavSlice.fiatTokenOf(bytes32) external returns (address) envfree;
    function _NavSlice.redemptionTokenOf(bytes32) external returns (address) envfree;
    function _NavSlice.currencyCount() external returns (uint256) envfree;
    function _NavSlice.currencyAt(uint256) external returns (bytes32) envfree;

    // SAFE: the pool position's two legs answered by any pair, the code's among them
    function CoreLib.reserves(address poolManager, DataTypes.Currency storage c) internal returns (uint256, uint256)
        => navSliceReservesCVL();
    // SAFE: the vpAMM's spot price answered by any value, the code's among them
    function CoreLib.rho(address poolManager, DataTypes.Currency storage c) internal returns (uint256)
        => navSliceRhoCVL();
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

// The pool's legs and price as the marks read them: one answer each in a rule.
persistent ghost uint256 ghostNavSlicePoolRedemption;

persistent ghost uint256 ghostNavSlicePoolFiat;

persistent ghost uint256 ghostNavSliceRho;

function navSliceReservesCVL() returns (uint256, uint256) {
    return (ghostNavSlicePoolRedemption, ghostNavSlicePoolFiat);
}

function navSliceRhoCVL() returns uint256 {
    return ghostNavSliceRho;
}

// One live currency on the registry, its redemption supply all in the pool position or parked.
function navSliceOneLiveCurrency(bytes32 id) returns bool {
    mathint supplyR = ghostWfTokenSupply[_NavSlice.redemptionTokenOf(id)];
    return _NavSlice.currencyCount() == 1 && _NavSlice.fiatTokenOf(id) != 0 && !_NavSlice.isTerminated(id)
        && supplyR > 0 && supplyR == _NavSlice.positionRedemptionOf(id) + _NavSlice.parkedRedemptionOf(id);
}

// --- reachability ---

// MV-RC-47: nav can read a live currency with redemption tokens in issue at a nonzero pool price.
rule rcMvNavCanReadALiveCurrencyAtANonzeroPrice() {
    bytes32 id = _NavSlice.currencyAt(0);
    bool live = navSliceOneLiveCurrency(id);

    uint256 navWad = _NavSlice.navWad();

    satisfy(live && ghostNavSliceRho > 0, "a live, priced currency's nav read completes");
}
