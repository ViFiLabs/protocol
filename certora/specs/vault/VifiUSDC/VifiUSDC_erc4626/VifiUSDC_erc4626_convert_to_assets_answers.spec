// The asset conversion is refused only on an overflow. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_senior_claims_width.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// ERC4626-24: outside a call into the protocol, the asset conversion fails only on an overflow past 256 bits.
// "MUST NOT revert unless due to integer overflow caused by an unreasonably large input."
// NOTE: Core views read as answering outside core calls and within model widths.
rule convertToAssetsRevertsOnlyOnOverflow(env e, uint256 shares) {
    setupVifiUSDCValidState(e);

    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    mathint netted = MV_CVL_NAV_WAD() > senior ? MV_CVL_NAV_WAD() - senior : 0;
    mathint navUnits = netted + USDC_TO_WAD_VU_CVL();
    mathint supplyUnits = ghostERC20TotalSupply256[_VifiUSDC] + 10^DECIMALS_OFFSET_VU_CVL();
    bool fits = VU_SENIOR_CLAIMS_FIT_WIDENED_TO_WAD() && supplyUnits <= max_uint256 && navUnits <= max_uint256
        && shares * navUnits / supplyUnits <= max_uint256;

    convertToAssets@withrevert(e, shares);

    assert(e.msg.value == 0 && fits => !lastReverted, "the asset conversion fails only past 256 bits");
}
