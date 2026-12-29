// Nav reads no token balance. Own file: by topic only; it could join nav_slice_terminated.

import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_tokens.spec";

// Nav against every token balance on the nav slice, the pool's legs and price free as on the live part's spec.

using WaterfallLibNavHarness as _NavSlice;

methods {
    function _NavSlice.navWad() external returns (uint256) envfree;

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

// MV-HL-243: the spot-price nav reads no token balance, the stable pool's fiat among them.
// NOTE: The rule writes the slice's balance map once, between its two nav reads.
// UNSAFE: a balance read inside the pool answers would not show
rule hlMvNavReadsNoTokenBalance() {
    uint256 navBefore = _NavSlice.navWad();

    // every holder's balance of every token moves here, the PoolManager's rwaFiat among them
    havoc ghostWfTokenBalance;

    uint256 navAfter = _NavSlice.navWad();

    assert(navAfter == navBefore, "nav stays put when every token balance moves");
}
