// A manager-fee call can start while the vault refuses its redeemers. Own file: the fee rules' conf stays as it ran.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// --- reachability ---

// MV-RC-67a: a manager-fee call can start while the liquidity report reads backing below its reservation.
// NOTE: The call may revert; the start is what the fee refusal rule's premise needs, whatever the call then does.
rule rcMvAManagerFeeCallCanStartWhileTheVaultRefusesItsRedeemers(env e, address to, uint256 amount) {
    SETUP_MV(e, e);
    requireInvariant reservationWithinFloat(e);
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    _MetaVifi.collectManagerFee@withrevert(e, to, amount);

    satisfy(backing < reserved && amount > 0, "a fee call starts while the vault refuses its redeemers");
}
