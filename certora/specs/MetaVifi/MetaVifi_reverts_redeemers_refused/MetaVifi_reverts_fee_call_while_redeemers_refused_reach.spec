// A manager-fee call can start while the vault refuses its redeemers. Own file: the fee rules' conf stays as it ran.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// --- reachability ---

// MV-RC-67a: a manager-fee call can start while the liquidity report reads backing below its reservation.
// NOTE: The call may revert; the start is what the fee refusal rule's premise needs, whatever the call then does.
// NOTE: The example asks for no more than the purse holds and names a recipient, the two things the call checks before
// it looks at the reservation.
// NOTE: The example asks for one raw unit; the check that refuses the call does not read the amount.
rule rcMvAManagerFeeCallCanStartWhileTheVaultRefusesItsRedeemers(env e, address to, uint256 amount) {
    SETUP_MV(e, e);
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);
    mathint purse = ghostMvTU256;

    _MetaVifi.collectManagerFee@withrevert(e, to, amount);

    satisfy(backing < reserved && amount > 0 && amount <= purse && to != 0,
        "a fee call within the purse starts while the vault refuses its redeemers");
}
