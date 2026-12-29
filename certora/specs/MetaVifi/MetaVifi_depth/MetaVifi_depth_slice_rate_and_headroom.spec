// The depth removal's floor shared by its rate half and its headroom half, which import it. Own file: the two halves share it.

import "../../shared/math.spec";
import "../../shared/bitops.spec";
import "../../shared/libraries/FullMath.spec";
import "../../shared/libraries/TickMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/models/PoolManager_cvl.spec";
import "../../shared/models/PoolManager_removal_tie_none.spec";
import "../setup/depth/MetaVifi_depth_slice_rate_and_headroom_definitions.spec";

// MV-UT-35, the joined rule, split into MV-HL-179b (the rate half, depth_slice_rate_part) and MV-HL-179c (the headroom
// half, depth_slice_headroom_part).
