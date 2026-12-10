// The no-live gain's setup with the rounding reserve the mark takes off a gain's backing; its name sorts after the
// no-live gain's definitions and the alias file's, whose alias its hook reads.

import "MetaVifi_waterfall_slice_no_live_gain_definitions.spec";

// The registry's rounding reserve as the mark reads it (WaterfallLib._markContext); the harness has no getter.
persistent ghost uint256 ghostWfRoundingReserve;

hook Sload uint256 val _WaterfallMark.ayc.roundingReserve {
    require(ghostWfRoundingReserve == val, "SAFE: binds the read to the registry's rounding reserve");
}
