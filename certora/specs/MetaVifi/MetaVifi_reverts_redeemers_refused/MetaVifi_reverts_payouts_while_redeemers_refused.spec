// Whether fee and fiat claims pay while the backing reads below the reservation. Own file: by topic only.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-RV-153: collectManagerFee refuses while the vault's liquidity report reads backing below its reservation.
rule rvMvCollectManagerFeeRefusesWhileTheVaultRefusesItsRedeemers(env e, address to, uint256 amount) {
    SETUP_MV(e, e);
    requireInvariant reservationWithinFloat(e);
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    _MetaVifi.collectManagerFee@withrevert(e, to, amount);
    bool reverted = lastReverted;

    assert(backing < reserved && amount > 0 => reverted,
        "no manager fee is paid while the vault refuses its redeemers");
}

// MV-RV-154: claimFiat refuses while the vault's liquidity report reads backing below its reservation.
rule rvMvClaimFiatRefusesWhileTheVaultRefusesItsRedeemers(env e, bytes32 id, uint256 fiatAmount) {
    SETUP_MV(e, e);
    requireInvariant reservationWithinFloat(e);
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    _MetaVifi.claimFiat@withrevert(e, id, fiatAmount);
    bool reverted = lastReverted;

    assert(backing < reserved && fiatAmount > 0 => reverted,
        "no fiat claim is paid while the vault refuses its redeemers");
}

// MV-RC-67: collectManagerFee can pay while the vault's liquidity report reads backing below its reservation.
rule rcMvCollectManagerFeeCanPayWhileTheVaultRefusesItsRedeemers(env e, address to, uint256 amount) {
    SETUP_MV(e, e);
    requireInvariant reservationWithinFloat(e);
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    _MetaVifi.collectManagerFee(e, to, amount);

    satisfy(backing < reserved && amount > 0, "a manager fee is paid while the vault refuses its redeemers");
}

// MV-RC-68: claimFiat can pay while the vault's liquidity report reads backing below its reservation.
rule rcMvClaimFiatCanPayWhileTheVaultRefusesItsRedeemers(env e, bytes32 id, uint256 fiatAmount) {
    SETUP_MV(e, e);
    requireInvariant reservationWithinFloat(e);
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    uint256 usdcOut = _MetaVifi.claimFiat(e, id, fiatAmount);

    satisfy(backing < reserved && usdcOut > 0, "a fiat claim pays while the vault refuses its redeemers");
}
