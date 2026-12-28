// A terminated currency adds nothing to nav. Own file: by topic only; it could join nav_slice_no_balance.

import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_tokens.spec";

// A terminated currency's part of nav on the nav slice, the pool's legs and price free as on the live part's spec.

using WaterfallLibNavHarness as _NavSlice;

methods {
    function _NavSlice.navWad() external returns (uint256) envfree;
    function _NavSlice.floatOf() external returns (uint256) envfree;
    function _NavSlice.isTerminated(bytes32) external returns (bool) envfree;
    function _NavSlice.fiatTokenOf(bytes32) external returns (address) envfree;
    function _NavSlice.currencyCount() external returns (uint256) envfree;
    function _NavSlice.currencyAt(uint256) external returns (bytes32) envfree;

    // SAFE: the pool position's two legs answered by any pair, the code's among them
    function CoreLib.reserves(address poolManager, DataTypes.Currency storage c) internal returns (uint256, uint256)
        => navSliceReservesCVL();
    // SAFE: the vpAMM's spot price answered by any value, the code's among them
    function CoreLib.rho(address poolManager, DataTypes.Currency storage c) internal returns (uint256)
        => navSliceRhoCVL();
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

// --- high_level ---

// MV-HL-239: a terminated currency adds nothing to nav.
// NOTE: With one registered currency on the registry, as the slice reads one.
rule hlMvATerminatedCurrencyAddsNothingToNav() {
    bytes32 id = _NavSlice.currencyAt(0);
    bool terminatedAlone = _NavSlice.currencyCount() == 1 && _NavSlice.fiatTokenOf(id) != 0
        && _NavSlice.isTerminated(id);

    uint256 navWad = _NavSlice.navWad();

    assert(terminatedAlone => navWad == _NavSlice.floatOf() * 10^12,
        "nav is the float alone when its one currency is terminated");
}
