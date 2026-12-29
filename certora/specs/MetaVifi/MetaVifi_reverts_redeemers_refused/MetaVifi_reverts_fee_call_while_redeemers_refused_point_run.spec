// Entry file for a manager-fee call while the redeemers wait, from one start after a venue loss. Own file: that start.

import "MetaVifi_reverts_fee_call_while_redeemers_refused_reach.spec";
import "../setup/currency/MetaVifi_refused_redeemers_fee_point_definitions.spec";

// The scene's setup word for word, then MV-RC-74d's vault: 199,500 USDC reserved, 106,000 left behind it.
override function SETUP_MV(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvRefusedFeeStart(e);
}

// The fee call checks its gas right before the reservation. For this start's one venue, whose reads are capped at
// 280,000, it asks for 866,879: three reads, with the 1/64 reserve taken twice. A transaction may use 2^24 at most.
hook GAS uint256 g {
    require(g >= 866879 && g <= 16777216, "SCOPE: the call holds the gas its reservation check asks for");
}

// NOTE: The rule as written, over the setup above; no other run file has it.
// NOTE: The amount and the recipient stay the rule's free inputs. The purse holds 1,500 USDC of the manager's fees.
use rule rcMvAManagerFeeCallCanStartWhileTheVaultRefusesItsRedeemers;
