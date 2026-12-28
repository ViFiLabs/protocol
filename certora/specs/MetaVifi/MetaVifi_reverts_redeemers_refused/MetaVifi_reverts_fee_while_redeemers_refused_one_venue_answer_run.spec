// Entry file for the manager fee's refusal, each venue answering alike on every read in a rule. Own file: its answers.

import "MetaVifi_reverts_payouts_while_redeemers_refused.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_read_word.spec";

// NOTE: The rule as written; only the venue reads change. The report and the fee read the unbooked loss in one block,
// and the fee refuses before it pulls from a venue, so on the chain both reads get the same answers.
use rule rvMvCollectManagerFeeRefusesWhileTheVaultRefusesItsRedeemers;
