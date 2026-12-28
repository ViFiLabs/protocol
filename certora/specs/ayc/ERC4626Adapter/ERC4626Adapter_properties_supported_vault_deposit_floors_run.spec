// Runs the supported vault's deposit refusals on what arithmetic gives of its floors. Own file: its own overrides.

import "ERC4626Adapter_properties_supported_vault.spec";
import "setup/ERC4626Adapter_properties_supported_vault_deposit_floors_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterAccountingNeighbours();
}

// The vault's floors are free here but for two facts the exact ones always keep, so no product stands on the path.
// The exact floors stay among the values allowed, so a Verified here holds for the deposit rule as written.

// NOTE: The parent as written, the vault's floors free within two facts the exact ones keep.
use rule rvAyDepositIntoASupportedVaultFailsOnlyForAStrangerAnOverflowOrARefusingVault;

// PROVER: the shares a deposit mints, free but for the two facts below, which the exact floors keep
override function accVenueSharesForDeposit(address vault, uint256 assets) returns mathint {
    mathint supply = ghostERC20TotalSupply256[vault];
    mathint total = ghostAccVenueAssets[vault];
    mathint held = ghostERC20Balances128[vault][_ERC4626Adapter];
    mathint minted = eaMintedShares(assets, supply, total);
    mathint valueBefore = eaSharesValue(held, supply, total);
    mathint valueAfter = eaSharesValue(held + minted, supply + minted, total + assets);
    bool provedFor = held <= supply && 0 <= total && total <= supply && (supply == 0 || total > 0);
    require(provedFor && assets <= max_uint128 && supply <= max_uint128 => minted <= max_uint256,
        "SAFE: by arithmetic on the exact floor, the shares a 128-bit deposit mints fit a word");
    require(provedFor => valueAfter >= valueBefore + assets - 1,
        "SAFE: by arithmetic on the exact floors, a deposit adds at least its USDC less one raw unit");
    return minted;
}

// PROVER: the preview, free but for what the deposit above requires of it
override function previewRedeemAccVenueCVL(address vault, uint256 shares) returns uint256 {
    if (ghostAccVenueRefusesPreviewRedeem(vault, ghostAccVenueState[vault])) {
        revert("the vault refuses the preview");
    }
    return require_uint256(eaSharesValue(shares, ghostERC20TotalSupply256[vault], ghostAccVenueAssets[vault]));
}

// PROVER: the deposit refusals the parent lists, over the same minted shares as the deposit
override function eaVaultRefusesADeposit(address vault, uint256 usdcIn) returns bool {
    mathint state = ghostAccVenueState[vault];
    mathint supply = ghostERC20TotalSupply256[vault];
    mathint assets = ghostAccVenueAssets[vault];
    mathint held = ghostERC20Balances128[vault][_ERC4626Adapter];
    mathint minted = supply > 0 && assets == 0 ? 0 : eaMintedShares(usdcIn, supply, assets);
    return ghostAccVenueRefusesDeposit(vault, state) || (supply > 0 && assets == 0)
        || (held > 0 && ghostAccVenueRefusesPreviewRedeem(vault, state))
        || (held + minted > 0 && ghostAccVenueRefusesPreviewRedeem(vault, state + 1));
}
