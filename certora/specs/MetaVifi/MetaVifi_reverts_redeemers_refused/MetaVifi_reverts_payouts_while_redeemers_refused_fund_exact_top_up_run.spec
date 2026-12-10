// Entry file for MV-RV-154 and MV-RC-68 with the venue funding answered as an exact top-up. Own file: the twin.

import "MetaVifi_reverts_payouts_while_redeemers_refused.spec";
import "../setup/venues/MetaVifi_ayc_fund_exact_top_up.spec";

// SCOPE: reverts_payouts_while_redeemers_refused_fund_exact_top_up.conf runs the two claimFiat rules that timed out
// at 75 min in reverts_payouts_while_redeemers_refused.conf (27-30 min before the first task, then one or two
// tasks pending to the cap), with AycLib.fund an exact top-up
// (setup/venues/MetaVifi_ayc_fund_exact_top_up.spec).
//   - MV-RV-154 (rvMvClaimFiatRefusesWhileTheVaultRefusesItsRedeemers): a pass is the code's refusal, as the setup
//     file argues: the model adds no revert and prunes no paying path (up to the token model's 128-bit bound).
//   - MV-RC-68 (rcMvClaimFiatCanPayWhileTheVaultRefusesItsRedeemers): a witness is a path where the venues top the
//     core up exactly, with no friction; it is read against the real fund (AycLib.fund) before any booking,
//     and the row fills only with those words.
// The manager-fee rules of the same conf (MV-RV-153, MV-RC-67) ended there and are not here.
use rule rvMvClaimFiatRefusesWhileTheVaultRefusesItsRedeemers;
use rule rcMvClaimFiatCanPayWhileTheVaultRefusesItsRedeemers;
