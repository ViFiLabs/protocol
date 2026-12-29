// Whether the manager fee pays while the backing reads below the reservation. Own file: by topic only.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-RV-153: collectManagerFee refuses while the backing reported to the vault is below its reservation.
// UNSAFE: a call for a zero amount is not checked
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
