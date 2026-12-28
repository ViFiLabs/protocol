// The pull of a venue's valuation on what arithmetic gives of the vault's floors. Own file: its own overrides.

import "ERC4626Adapter_issue_restatements.spec";
import "setup/ERC4626Adapter_properties_supported_vault_deposit_floors_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterAccountingNeighbours();
}

// The vault's divisions and mulDiv are free here but for one fact the exact ones always keep, so no product stands on
// the path. The exact values stay among those allowed, so a Verified here holds for the rule as written.

// NOTE: The parent as written, the vault's floors free within the one fact the exact ones keep.
use rule hlAyAPullOfTheValuationLeavesSharesWorthAtMostTheValueAboveIt;

// PROVER: the shares a withdrawal burns, free but for the fact below, which the exact floors keep
override function accVenueSharesForWithdraw(address vault, uint256 assets) returns mathint {
    mathint supply = ghostERC20TotalSupply256[vault];
    mathint total = ghostAccVenueAssets[vault];
    mathint held = ghostERC20Balances128[vault][_ERC4626Adapter];
    if (supply == 0) {
        return to_mathint(assets);
    }
    mathint burnt;
    require(burnt >= 0, "SAFE: a rounded-up quotient of numbers that are not negative");
    mathint valueBefore = eaSharesValue(held, supply, total);
    mathint valueAfter = eaSharesValue(held - burnt, supply - burnt, total - assets);
    bool provedFor = held <= supply && total > 0 && assets <= total && burnt <= held && burnt < supply;
    require(provedFor => valueAfter <= valueBefore - assets,
        "SAFE: by arithmetic on the exact floors, a pull takes at least its USDC off the value of the shares left");
    return burnt;
}

// PROVER: the preview, free but for what the withdrawal above requires of it
override function previewRedeemAccVenueCVL(address vault, uint256 shares) returns uint256 {
    if (ghostAccVenueRefusesPreviewRedeem(vault, ghostAccVenueState[vault])) {
        revert("the vault refuses the preview");
    }
    return require_uint256(eaSharesValue(shares, ghostERC20TotalSupply256[vault], ghostAccVenueAssets[vault]));
}

// PROVER: the value the rule reads, over the same floors as the preview
override function grossValueOfTheAdaptersShares() returns mathint {
    address vault = _ERC4626Adapter.vault();
    return eaSharesValue(ghostERC20Balances128[vault][_ERC4626Adapter], ghostERC20TotalSupply256[vault],
        ghostAccVenueAssets[vault]);
}

// The gain ceiling's and the basis cut's quotient, free, but one answer for one set of numbers, as the exact one.
persistent ghost ghostEaFreeQuotient(mathint, mathint, mathint, bool) returns uint256;

// PROVER: the gain ceiling and the basis cut, free and never refusing; the rule holds for any ceiling
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    return ghostEaFreeQuotient(numerator, multiplier, denominator, roundingUp);
}
