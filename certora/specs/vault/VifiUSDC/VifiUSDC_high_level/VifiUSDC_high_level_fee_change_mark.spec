// Whether a fee change bills elapsed fees only after the keeper's mark, or can before any valuation update. Own file: its own definitions.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/pricing/VifiUSDC_high_level_fee_change_mark_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws; it also notes where the first mark fell
// against the vault's fee clock, which the accrual moves to the block's time.
override function onMarkVifiKeeperCVL(env e) {
    if (ghostVuCcMarksSeen == 0) {
        ghostVuCcFeeClockAtFirstMark = ghostVuLastFeeAccrual64;
    }
    ghostVuCcMarksSeen = ghostVuCcMarksSeen + 1;
    mvMarkYieldEffectCVL();
}

// --- high_level ---

// VU-HL-38: a fee change bills the elapsed management fee only after the keeper marks the yield.
rule hlVuAFeeChangeBillsTheManagementFeeOnlyAfterAMark(env e, uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) {
    setupVifiUSDCValidState(e);
    require(ghostVuCcMarksSeen == 0, "SAFE: the rule's own count of the keeper's marks, started at zero");
    mathint clockBefore = ghostVuLastFeeAccrual64;
    bool billsTime = ghostVuMgmtFeeBps16 != 0 && to_mathint(e.block.timestamp) != clockBefore
        && ghostERC20TotalSupply256[_VifiUSDC] > 0;

    setFees(e, entry, exit, mgmt, perf);

    assert(billsTime => ghostVuCcMarksSeen > 0 && ghostVuCcFeeClockAtFirstMark == clockBefore,
        "the management time is priced on a freshly marked NAV");
}

// VU-HL-39: once time has passed, a fee change bills the old performance rate only after the keeper's mark.
rule hlVuAFeeChangeBillsTheOldPerformanceRateOnlyAfterAMark(env e, uint16 entry, uint16 exit, uint16 mgmt,
    uint16 perf)
{
    setupVifiUSDCValidState(e);
    require(ghostVuCcMarksSeen == 0, "SAFE: the rule's own count of the keeper's marks, started at zero");
    mathint clockBefore = ghostVuLastFeeAccrual64;
    bool billsGain = ghostVuPerfFeeBps16 != 0 && to_mathint(e.block.timestamp) != clockBefore
        && ghostERC20TotalSupply256[_VifiUSDC] > 0;

    setFees(e, entry, exit, mgmt, perf);

    assert(billsGain => ghostVuCcMarksSeen > 0 && ghostVuCcFeeClockAtFirstMark == clockBefore,
        "the gain over the high water mark is priced on a freshly marked share price");
}

// --- reachability ---

// VU-RC-24: a fee change can bill the elapsed management fee before any valuation update.
rule rcVuAFeeChangeCanBillTheManagementFeeBeforeAMark(env e, uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) {
    setupVifiUSDCValidState(e);
    require(ghostVuCcMarksSeen == 0, "SCOPE: the rule's own count of the keeper's marks, started at zero");
    mathint clockBefore = ghostVuLastFeeAccrual64;
    mathint billedBefore = VU_CC_BILLED_WAD();
    bool billsTime = ghostVuMgmtFeeBps16 != 0 && to_mathint(e.block.timestamp) != clockBefore
        && ghostERC20TotalSupply256[_VifiUSDC] > 0;

    setFees(e, entry, exit, mgmt, perf);

    satisfy(billsTime && VU_CC_BILLED_WAD() > billedBefore
        && (ghostVuCcMarksSeen == 0 || ghostVuCcFeeClockAtFirstMark != clockBefore),
        "the time fee is queued on a NAV no mark has refreshed");
}

// VU-RC-25: once time has passed, a fee change can bill the old performance rate before any valuation update.
rule rcVuAFeeChangeCanBillTheOldPerformanceRateBeforeAMark(env e, uint16 entry, uint16 exit, uint16 mgmt,
    uint16 perf)
{
    setupVifiUSDCValidState(e);
    require(ghostVuCcMarksSeen == 0, "SCOPE: the rule's own count of the keeper's marks, started at zero");
    mathint clockBefore = ghostVuLastFeeAccrual64;
    mathint markBefore = ghostVuHighWaterMark256;
    bool billsGain = ghostVuPerfFeeBps16 != 0 && to_mathint(e.block.timestamp) != clockBefore
        && ghostERC20TotalSupply256[_VifiUSDC] > 0;

    setFees(e, entry, exit, mgmt, perf);

    satisfy(billsGain && ghostVuHighWaterMark256 > markBefore
        && (ghostVuCcMarksSeen == 0 || ghostVuCcFeeClockAtFirstMark != clockBefore),
        "the gain is billed and the high water mark raised on a price no mark has refreshed");
}
