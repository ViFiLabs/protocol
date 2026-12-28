// Both conversions fail only on ether or an overflow, one rule per overflow cause; total assets answer. The NAV side
// cannot pass 256 bits in this model (the core model keeps the NAV under 2^169), so it has no rule. Own file: by
// topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_senior_claims_width.spec";
import "../setup/core/VifiUSDC_erc4626_conversions_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// ERC4626-24: while the protocol's views answer, the asset conversion fails only on a 256-bit overflow.
// "MUST NOT revert unless due to integer overflow caused by an unreasonably large input."
// NOTE: Core views read as answering outside core calls and within model widths.
rule convertToAssetsRevertsOnlyOnOverflow(env e, uint256 shares) {
    setupVifiUSDCValidState(e);
    require VU_NO_ETHER_SENT(e);
    require VU_SENIOR_CLAIMS_FIT_WIDENED_TO_WAD();
    require VU_NAV_UNITS_FIT();
    require VU_SUPPLY_UNITS_FIT();
    require VU_ASSETS_ANSWER_FITS(shares);

    convertToAssets@withrevert(e, shares);

    assert(!lastReverted, "the asset conversion fails only past 256 bits");
}

// ERC4626-24b: the asset conversion refuses senior claims that do not fit 256 bits in WAD.
rule rvVuConvertToAssetsRefusesSeniorClaimsPastTheWidth(env e, uint256 shares) {
    setupVifiUSDCValidState(e);
    require !VU_SENIOR_CLAIMS_FIT_WIDENED_TO_WAD();

    convertToAssets@withrevert(e, shares);

    assert(lastReverted, "senior claims past 256 bits in WAD are refused");
}

// ERC4626-24d: the asset conversion refuses a supply side that does not fit 256 bits.
// NOTE: No setup: the setup's bounded balances keep the supply far under this width; the refusal holds in every state.
rule rvVuConvertToAssetsRefusesASupplySidePastTheWidth(env e, uint256 shares) {
    require !VU_SUPPLY_UNITS_FIT();

    convertToAssets@withrevert(e, shares);

    assert(lastReverted, "a supply side past 256 bits is refused");
}

// ERC4626-24e: the asset conversion refuses an answer that does not fit 256 bits.
rule rvVuConvertToAssetsRefusesAnAnswerPastTheWidth(env e, uint256 shares) {
    setupVifiUSDCValidState(e);
    require !VU_ASSETS_ANSWER_FITS(shares);

    convertToAssets@withrevert(e, shares);

    assert(lastReverted, "an answer past 256 bits is refused");
}

// ERC4626-23: while the protocol's views answer, the share conversion fails only on a 256-bit overflow.
// "MUST NOT revert unless due to integer overflow caused by an unreasonably large input."
// NOTE: Core views read as answering outside core calls and within model widths.
rule convertToSharesRevertsOnlyOnOverflow(env e, uint256 assets) {
    setupVifiUSDCValidState(e);
    require VU_NO_ETHER_SENT(e);
    require VU_SENIOR_CLAIMS_FIT_WIDENED_TO_WAD();
    require VU_ASSETS_WIDENED_TO_WAD_FIT(assets);
    require VU_SUPPLY_UNITS_FIT();
    require VU_NAV_UNITS_FIT();
    require VU_SHARES_ANSWER_FITS(assets);

    convertToShares@withrevert(e, assets);

    assert(!lastReverted, "the share conversion fails only past 256 bits");
}

// ERC4626-23b: the share conversion refuses senior claims that do not fit 256 bits in WAD.
rule rvVuConvertToSharesRefusesSeniorClaimsPastTheWidth(env e, uint256 assets) {
    setupVifiUSDCValidState(e);
    require !VU_SENIOR_CLAIMS_FIT_WIDENED_TO_WAD();

    convertToShares@withrevert(e, assets);

    assert(lastReverted, "senior claims past 256 bits in WAD are refused");
}

// ERC4626-23c: the share conversion refuses assets that do not fit 256 bits in WAD.
rule rvVuConvertToSharesRefusesAssetsPastTheWidth(env e, uint256 assets) {
    setupVifiUSDCValidState(e);
    require !VU_ASSETS_WIDENED_TO_WAD_FIT(assets);

    convertToShares@withrevert(e, assets);

    assert(lastReverted, "assets past 256 bits in WAD are refused");
}

// ERC4626-23d: the share conversion refuses a supply side that does not fit 256 bits.
// NOTE: No setup: the setup's bounded balances keep the supply far under this width; the refusal holds in every state.
rule rvVuConvertToSharesRefusesASupplySidePastTheWidth(env e, uint256 assets) {
    require !VU_SUPPLY_UNITS_FIT();

    convertToShares@withrevert(e, assets);

    assert(lastReverted, "a supply side past 256 bits is refused");
}

// ERC4626-23f: the share conversion refuses an answer that does not fit 256 bits.
rule rvVuConvertToSharesRefusesAnAnswerPastTheWidth(env e, uint256 assets) {
    setupVifiUSDCValidState(e);
    require !VU_SHARES_ANSWER_FITS(assets);

    convertToShares@withrevert(e, assets);

    assert(lastReverted, "an answer past 256 bits is refused");
}

// ERC4626-15: while the protocol's views answer, reading the vault's total assets never fails.
// "MUST NOT revert."
// NOTE: Core views read as answering outside core calls and within model widths.
rule totalAssetsNeverReverts(env e) {
    setupVifiUSDCValidState(e);
    require(VU_SENIOR_CLAIMS_FIT_WIDENED_TO_WAD(),
        "UNSAFE: the unpaid obligations plus pending fees, widened to WAD, fit 256 bits");

    totalAssets@withrevert(e);

    assert(!lastReverted, "the total assets are always readable");
}
