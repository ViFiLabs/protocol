// Whether rent pays while the backing reads below the reservation. Own file: by topic only.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-RV-156: claimRent pays no rent while the vault's liquidity report reads backing below its reservation.
rule rvMvClaimRentPaysNothingWhileTheVaultRefusesItsRedeemers(env e, bytes32 id, address holder) {
    SETUP_MV(e, e);
    requireInvariant reservationWithinFloat(e);
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    uint256 usdcOut = _MetaVifi.claimRent@withrevert(e, id, holder);
    bool reverted = lastReverted;

    assert(backing < reserved && !reverted => usdcOut == 0,
        "no rent is paid while the vault refuses its redeemers");
}

// MV-RC-72: claimRent can pay while the vault's liquidity report reads backing below its reservation.
rule rcMvClaimRentCanPayWhileTheVaultRefusesItsRedeemers(env e, bytes32 id, address holder) {
    SETUP_MV(e, e);
    requireInvariant reservationWithinFloat(e);
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    uint256 usdcOut = _MetaVifi.claimRent(e, id, holder);

    satisfy(backing < reserved && usdcOut > 0, "rent is paid while the vault refuses its redeemers");
}
