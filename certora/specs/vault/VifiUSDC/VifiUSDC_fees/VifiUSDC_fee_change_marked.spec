// A fee change marks, then bills at the old rates, none under the mark. Own file: its own definitions.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_two_run_definitions.spec";
import "../setup/pricing/VifiUSDC_depth_fee_floor_answers_definitions.spec";
import "../setup/pricing/VifiUSDC_fee_change_marked_definitions.spec";

// The fee change restated for the fixed code: it marks the venues before it bills, so its fees are owed on the book
// that mark leaves, and it refuses entry plus exit under the depth fee floor.

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws; the twins note the book it leaves.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
    noteVuFmMarkCVL();
}

// --- high_level ---

// VU-HL-56a: with no performance fee, a fee change bills the elapsed time at the old rate.
// NOTE: The time fee is owed on the netted NAV the fee change's own mark leaves; with no shares, no mark and no fee.
// NOTE: Checked with no performance fee in force.
rule hlVuFeeChangeBillsTheElapsedTimeAtTheOldRateOnTheMarkedNav(env e, uint16 entry, uint16 exit, uint16 mgmt,
    uint16 perf)
{
    setupVifiUSDCValidState(e);
    require(ghostVuPerfFeeBps16 == 0, "SCOPE: no performance fee in force, so the old rates bill the time alone");
    require(!ghostVuFmMarked, "SAFE: the rule's own record of the call's mark starts unset");

    mathint rate = ghostVuMgmtFeeBps16;
    mathint elapsed = e.block.timestamp - ghostVuLastFeeAccrual64;
    mathint supply = ghostERC20TotalSupply256[_VifiUSDC];
    mathint navBefore = liveNav(e);
    mathint billedBefore = (ghostVuPendingFees256 + ghostMvCvlTU256) * 1000000000000 + ghostVuFeeDustWad256;

    setFees(e, entry, exit, mgmt, perf);

    // Queued or booked, in WAD with the carried remainder: the fee booking only moves it between the two.
    mathint billed = (ghostVuPendingFees256 + ghostMvCvlTU256) * 1000000000000 + ghostVuFeeDustWad256 - billedBefore;
    mathint nav = ghostVuFmMarked ? ghostVuFmNavAtMark : navBefore;
    mathint accrued = rate == 0 || supply == 0 ? 0 : nav * rate * elapsed / (BPS_VU_CVL() * 31536000);
    mathint owed = accrued < nav ? accrued : nav;

    assert(billed == owed, "the elapsed time is billed at the old management rate on the marked NAV");
}

// VU-HL-82a: with no management fee, a fee change bills past gain at the old performance rate.
// NOTE: Checked with no management fee in force; the gain is read at the share price the fee change's own mark leaves.
rule hlVuFeeChangeBillsTheGainAboveTheMarkAtTheOldRateOnTheMarkedPrice(env e, uint16 entry, uint16 exit, uint16 mgmt,
    uint16 perf)
{
    setupVifiUSDCValidState(e);
    require(!ghostVuFmMarked, "SAFE: the rule's own record of the call's mark starts unset");

    bool noManagementFee = ghostVuMgmtFeeBps16 == 0;
    mathint rate = ghostVuPerfFeeBps16;
    mathint supply = ghostERC20TotalSupply256[_VifiUSDC];
    mathint priceBefore = sharePrice(e);
    mathint mark = ghostVuHighWaterMark256;
    mathint billedBefore = (ghostVuPendingFees256 + ghostMvCvlTU256) * 1000000000000 + ghostVuFeeDustWad256;

    setFees(e, entry, exit, mgmt, perf);

    // Queued or booked, in WAD with the carried remainder: the fee booking only moves it between the two.
    mathint billed = (ghostVuPendingFees256 + ghostMvCvlTU256) * 1000000000000 + ghostVuFeeDustWad256 - billedBefore;
    mathint price = ghostVuFmMarked ? VU_FM_PRICE_AT(ghostVuFmNavAtMark, supply) : priceBefore;
    mathint owed = rate == 0 || supply == 0 || price <= mark ? 0
        : (price - mark) * supply / WAD_VU_CVL() * rate / BPS_VU_CVL();

    assert(noManagementFee => billed == owed, "the gain over the mark is billed at the old performance rate");
}

// VU-HL-80a: with both fees on, fee changes lift the mark only on gain after management fees.
// NOTE: The price after the management fee is read on the netted NAV the fee change's own mark leaves.
rule hlVuThePerformanceMarkReadsThePriceAfterTheManagementFeeOnTheMarkedNav(env e, uint16 entry, uint16 exit,
    uint16 mgmt, uint16 perf)
{
    setupVifiUSDCValidState(e);
    require(!ghostVuFmMarked, "SAFE: the rule's own record of the call's mark starts unset");

    bool bothCharged = ghostVuMgmtFeeBps16 != 0 && ghostVuPerfFeeBps16 != 0;
    mathint rate = ghostVuMgmtFeeBps16;
    mathint supply = ghostERC20TotalSupply256[_VifiUSDC];
    mathint bookedBefore = liveNav(e);
    mathint elapsed = to_mathint(e.block.timestamp) - ghostVuLastFeeAccrual64;
    mathint markBefore = ghostVuHighWaterMark256;

    setFees(e, entry, exit, mgmt, perf);

    mathint booked = ghostVuFmMarked ? ghostVuFmNavAtMark : bookedBefore;
    mathint accrued = booked * rate * elapsed / (BPS_VU_CVL() * SECONDS_PER_YEAR_VU_CVL());
    mathint owed = accrued < booked ? accrued : booked;
    mathint net = booked > owed ? booked - owed : 0;
    mathint price = (net + USDC_TO_WAD_VU_CVL()) * WAD_VU_CVL() / (supply + 10^DECIMALS_OFFSET_VU_CVL());

    assert(bothCharged && supply != 0 && e.block.timestamp <= max_uint64 && price <= markBefore
        => ghostVuHighWaterMark256 == markBefore,
        "the mark holds when the price after the management fee on the marked NAV does not top it");
}

// VU-HL-67a: with no management fee, a fee change bills nothing at or under the mark.
// NOTE: Checked with no management fee in force.
rule hlVuNoPerformanceFeeAtOrBelowTheMarkOnTheMarkedPrice(env e, uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) {
    setupVifiUSDCValidState(e);
    require(!ghostVuFmMarked, "SAFE: the rule's own record of the call's mark starts unset");

    bool noManagementFee = ghostVuMgmtFeeBps16 == 0;
    mathint supply = ghostERC20TotalSupply256[_VifiUSDC];
    mathint priceBefore = sharePrice(e);
    mathint mark = ghostVuHighWaterMark256;
    mathint feesBefore = ghostVuPendingFees256 + ghostMvCvlTU256;

    setFees(e, entry, exit, mgmt, perf);

    mathint price = ghostVuFmMarked ? VU_FM_PRICE_AT(ghostVuFmNavAtMark, supply) : priceBefore;

    assert(noManagementFee && price <= mark => ghostVuPendingFees256 + ghostMvCvlTU256 == feesBefore,
        "no fee is billed at or under the mark with no management fee");
}

// --- reverts ---
