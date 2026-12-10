// Entry file for MV-RV-156 and MV-RC-72 with the venue funding answered as an exact top-up. Own file: the twin.

import "MetaVifi_reverts_rent_while_redeemers_refused.spec";
import "../setup/venues/MetaVifi_ayc_fund_exact_top_up.spec";

// SCOPE: reverts_rent_while_redeemers_refused_fund_exact_top_up.conf runs the two claimRent rules that timed out at
// 75 min without the top-up (26-28 min before the first task, then one or two tasks pending to the cap), with
// AycLib.fund an exact top-up
// (setup/venues/MetaVifi_ayc_fund_exact_top_up.spec).
//   - MV-RV-156 (rvMvClaimRentPaysNothingWhileTheVaultRefusesItsRedeemers): «no revert pays nothing»; usdcOut is
//     fixed in TerminationLib.claimRent before fund runs, and the model only removes reverts, so a pass is the code's.
//   - MV-RC-72 (rcMvClaimRentCanPayWhileTheVaultRefusesItsRedeemers): satisfied with the rent paid from idle USDC;
//     the venue funding is not reached, so the exact top-up plays no part in the witness.
use rule rvMvClaimRentPaysNothingWhileTheVaultRefusesItsRedeemers;
use rule rcMvClaimRentCanPayWhileTheVaultRefusesItsRedeemers;
