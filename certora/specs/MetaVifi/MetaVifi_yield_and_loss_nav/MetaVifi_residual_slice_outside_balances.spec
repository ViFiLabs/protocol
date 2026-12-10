// The backing comparison reads no balance held outside the core. Own file: it runs on the residual harness alone.

import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_tokens.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";

// The backing comparison against the balances held outside the core, on a slice of its own, the venues answered as
// on the waterfall slice.

using WaterfallLibResidualHarness as _Residual;

methods {
    function _Residual.impairmentResidual(uint256, uint256) external returns (uint256, uint256);
}

// --- unit_tests ---

// MV-UT-129: the backing comparison reads no balance held outside the core, the ssAMM's rwaFiat among them.
// NOTE: The rule writes the slice's balance map once, between its two reads.
rule utMvTheBackingComparisonReadsNoBalanceOutsideTheCore(env e, uint256 aU, uint256 tU) {
    uint256 residualBefore;
    uint256 claimBefore;
    residualBefore, claimBefore = _Residual.impairmentResidual(e, aU, tU);

    // every balance held outside the core moves here, the PoolManager's rwaFiat among them
    havoc ghostWfTokenBalance assuming forall address token.
        ghostWfTokenBalance@new[token][_Residual] == ghostWfTokenBalance@old[token][_Residual];

    uint256 residualAfter;
    uint256 claimAfter;
    residualAfter, claimAfter = _Residual.impairmentResidual(e, aU, tU);

    assert(residualAfter == residualBefore && claimAfter == claimBefore,
        "the residual and the claim stay put when outside balances move");
}
