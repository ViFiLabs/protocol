// The NAV at exit value of one live currency. Own file: the exit arm's harness and its pool answers.

import "../../shared/math.spec";
import "../../shared/libraries/ExitMath.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_tokens.spec";

using WaterfallLibNavExitHarness as _NavExit;

methods {
    function _NavExit.navAtExitWad() external returns (uint256) envfree;
    function _NavExit.floatOf() external returns (uint256) envfree;
    function _NavExit.escrowOf(bytes32) external returns (uint256) envfree;
    function _NavExit.hubOf(bytes32) external returns (uint256) envfree;
    function _NavExit.vaultFeeOf(bytes32) external returns (uint256) envfree;
    function _NavExit.parkedFiatOf(bytes32) external returns (uint256) envfree;
    function _NavExit.isTerminated(bytes32) external returns (bool) envfree;
    function _NavExit.fiatTokenOf(bytes32) external returns (address) envfree;
    function _NavExit.redemptionTokenOf(bytes32) external returns (address) envfree;
    function _NavExit.currencyCount() external returns (uint256) envfree;
    function _NavExit.currencyAt(uint256) external returns (bytes32) envfree;

    // SAFE: the pool position's two legs answered by any pair, the code's among them
    function CoreLib.reserves(address poolManager, DataTypes.Currency storage c) internal returns (uint256, uint256)
        => navExitReservesCVL();
    // SAFE: the curve's two reserves answered by any pair, the code's among them
    function CoreLib.curveReserves(address poolManager, DataTypes.Currency storage c) internal
        returns (uint256, uint256) => navExitCurveReservesCVL();
}

// The pool's legs and the curve's reserves as the exit arm reads them: one answer each in a rule.
persistent ghost uint256 ghostNavExitPoolRedemption;

persistent ghost uint256 ghostNavExitPoolFiat;

persistent ghost uint256 ghostNavExitCurveRedemption;

persistent ghost uint256 ghostNavExitCurveFiat;

function navExitReservesCVL() returns (uint256, uint256) {
    return (ghostNavExitPoolRedemption, ghostNavExitPoolFiat);
}

function navExitCurveReservesCVL() returns (uint256, uint256) {
    return (ghostNavExitCurveRedemption, ghostNavExitCurveFiat);
}

// The gross USDC an exit of all circulating fiat redeems, WAD, rounded up to USDC precision, as the exit sizing gives.
function navExitGrossWad(bytes32 id) returns mathint {
    mathint fiatSupply = ghostWfTokenSupply[_NavExit.fiatTokenOf(id)];
    mathint redemptionSupply = ghostWfTokenSupply[_NavExit.redemptionTokenOf(id)];
    if (redemptionSupply == 0) {
        return 0;
    }
    mathint circulating = fiatSupply - ghostNavExitPoolFiat - _NavExit.parkedFiatOf(id);
    if (circulating == 0) {
        return 0;
    }
    uint256 exitR = ghostOptimalR(require_uint256(circulating), ghostNavExitCurveRedemption, ghostNavExitCurveFiat,
        require_uint256(fiatSupply * 1000000000000000000 / redemptionSupply));
    return (exitR + 999999999999) / 1000000000000 * 1000000000000;
}

// --- high_level ---

// MV-HL-293: with one live currency, nav is the float plus its books' excess over exit value.
// NOTE: The books are its escrow, hub and vault fee book, and the excess is floored at zero.
rule hlMvTheNavOfOneLiveCurrencyIsItsBooksLessItsExitValue() {
    bytes32 id = _NavExit.currencyAt(0);
    require(_NavExit.currencyCount() == 1 && !_NavExit.isTerminated(id), "SCOPE: one live currency on the registry");
    mathint books = (_NavExit.escrowOf(id) + _NavExit.hubOf(id) + _NavExit.vaultFeeOf(id)) * 1000000000000;
    mathint exitGross = navExitGrossWad(id);

    uint256 navWad = _NavExit.navAtExitWad();

    assert(navWad == _NavExit.floatOf() * 1000000000000 + (books > exitGross ? books - exitGross : 0),
        "nav is the float plus the currency's books less its exit value, floored at zero");
}
