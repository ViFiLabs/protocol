// Probe layer: the imported layer plus the VARQLib block, so the swap legs write nothing and answer free values; each
// function keeps the core's own frame: lock and pause gates, mint, payout, location check. GuarantorLib runs as code.

import "MetaVifi_cw3_swapcut2.spec";
import "../libmodels/VARQLib_model.spec";
