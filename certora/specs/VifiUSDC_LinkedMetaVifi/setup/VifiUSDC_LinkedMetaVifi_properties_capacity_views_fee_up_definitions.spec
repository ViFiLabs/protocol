import "VifiUSDC_LinkedMetaVifi_properties_capacity_views_definitions.spec";
import "../../vault/VifiUSDC/setup/pricing/VifiUSDC_fees_rounded_up_definitions.spec";

// The capacity views' deposit and mint promises restated for the fixed code: the deposit's shares at its assets less
// the entry fee rounded up, and the mint's charge as the fixed _grossForShares rounds it.

// The deposit's assets less the entry fee rounded up buy at least one share at the pre-state's price.
function umDepositBuysAShareFeeUp(env e, uint256 assets) returns bool {
    mathint fee = VU_ENTRY_FEE_ROUNDED_UP(assets, ghostVuEntryFeeBps16);
    return _VifiUSDC.convertToShares(e, require_uint256(assets - fee)) > 0;
}

// The USDC a mint of shares charges at the pre-state's NAV on the fixed code, its gross-up rounded up; the mint's own
// fee accrual can only lower that NAV, and the charge with it.
function umMintGrossAtThePreStateFeeUp(env e, uint256 shares) returns mathint {
    mathint supplyAndOffset = ghostERC20TotalSupply256[_VifiUSDC] + 10 ^ 12;
    mathint wad = (shares * (_VifiUSDC.liveNav(e) + 10 ^ 12) + supplyAndOffset - 1) / supplyAndOffset;
    mathint net = (wad + 10 ^ 12 - 1) / 10 ^ 12;
    mathint keep = BPS_VU_CVL() - ghostVuEntryFeeBps16;
    return (net * BPS_VU_CVL() + keep - 1) / keep;
}
