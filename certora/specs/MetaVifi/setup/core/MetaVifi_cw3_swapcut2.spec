// Probe layer: the imported layer plus the AycLib and TerminationLib blocks, so the contraction payout's funding
// (AycLib.fund) and the theta clock (TerminationLib.syncTheta) answer free values; VARQLib, GuarantorLib run as code.

import "MetaVifi_cw3_swapcut1.spec";
import "../libmodels/AycLib_model.spec";
import "../libmodels/TerminationLib_model.spec";
