// Entry file for expansion headroom, its sizing steps answered by their rules. Own file: each run verifies one entry file.

import "../MetaVifi_high_level/MetaVifi_high_level.spec";
import "../setup/currency/MetaVifi_high_level_expansion_over_steps_cuts.spec";

use rule hlMvExpansionAtOrBelowOracleRateNeverLowersHeadroom;
