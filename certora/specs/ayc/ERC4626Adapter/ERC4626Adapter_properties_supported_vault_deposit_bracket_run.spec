// Runs the supported vault's deposit refusals with the vault's divisions bracketed. Own file: its own overrides.

import "ERC4626Adapter_properties_supported_vault.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterAccountingNeighbours();
}

// Each bracket binds the one integer its two products enclose, the exact quotient, so the run has the original's
// values on every path and a Verified holds for the rule as written.

// NOTE: The parent as written, the vault's share divisions, the deposit list's mint and mulDiv bracketed by products.
use rule rvAyDepositIntoASupportedVaultFailsOnlyForAStrangerAnOverflowOrARefusingVault;

// PROVER: the shares a deposit mints, floor(assets * S / A), bracketed by two products instead of /; a vault with
// shares and no assets is refused before the mint, so 0 stands there
override function accVenueSharesForDeposit(address vault, uint256 assets) returns mathint {
    mathint s = ghostERC20TotalSupply256[vault];
    mathint a = ghostAccVenueAssets[vault];
    if (s == 0) {
        return to_mathint(assets);
    }
    if (a == 0) {
        return 0;
    }
    mathint minted;
    require(minted * a <= assets * s && (minted + 1) * a > assets * s,
        "SAFE: binds the quotient, the one integer the two products bracket");
    return minted;
}

// PROVER: the preview, floor(shares * A / S), bracketed by two products instead of /
override function previewRedeemAccVenueCVL(address vault, uint256 shares) returns uint256 {
    if (ghostAccVenueRefusesPreviewRedeem(vault, ghostAccVenueState[vault])) {
        revert("the vault refuses the preview");
    }
    mathint s = ghostERC20TotalSupply256[vault];
    if (s == 0) {
        return 0;
    }
    mathint value;
    require(value * s <= shares * ghostAccVenueAssets[vault] && (value + 1) * s > shares * ghostAccVenueAssets[vault],
        "SAFE: binds the quotient, the one integer the two products bracket");
    return require_uint256(value);
}

// PROVER: the deposit refusals the parent lists, the minted shares bracketed by two products instead of /
override function eaVaultRefusesADeposit(address vault, uint256 usdcIn) returns bool {
    mathint state = ghostAccVenueState[vault];
    mathint supply = ghostERC20TotalSupply256[vault];
    mathint assets = ghostAccVenueAssets[vault];
    mathint held = ghostERC20Balances128[vault][_ERC4626Adapter];
    mathint quotient;
    require(assets == 0 || (quotient * assets <= usdcIn * supply && (quotient + 1) * assets > usdcIn * supply),
        "SAFE: binds the quotient, the one integer the two products bracket");
    mathint minted = supply == 0 ? to_mathint(usdcIn) : (assets == 0 ? 0 : quotient);
    return ghostAccVenueRefusesDeposit(vault, state) || (supply > 0 && assets == 0)
        || (held > 0 && ghostAccVenueRefusesPreviewRedeem(vault, state))
        || (held + minted > 0 && ghostAccVenueRefusesPreviewRedeem(vault, state + 1));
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
