// Entry file for the USDC cover at the five payers. Own file: it answers the venue payout in one step.

import "MetaVifi_valid_state_baseline_run.spec";
import "../setup/venues/MetaVifi_ayc_fund_exactly_paid.spec";

// UNSAFE: conf cuts all but claimFiat, claimRent, drawFloat, collectManagerFee, contraction

use invariant custodySlackNonNegative;
