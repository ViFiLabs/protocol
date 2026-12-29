// Whether a capped accrual that carried fee dust leaves a deposit refused. Own file: VU-RC-53's closure untouched.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_two_run_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The admitted start of VU-RC-53's conf word for word: the scene's valid state, then the fee clock as the
// constructor and _accrueTimeFees stamp it.
override function setupVifiUSDCValidState(env e) {
    setupVifiUSDC(e);
    requireVifiUSDCInvariants(e);
    require(ghostVuLastFeeAccrual64 != 0 && ghostVuLastFeeAccrual64 <= e.block.timestamp,
        "SAFE: the constructor and each accrual stamp the block time");
}

// --- reachability ---

// VU-RC-54: after a capped dust accrual, a positive deposit in the same block can be refused.
// NOTE: The same deposit first runs from the state before the accrual, at the fee stamp, and returns there.
rule rcVuADepositAfterACappedDustAccrualCanBeRefused(env e, env eStamp, env eDep, uint16 entry, uint16 exit,
    uint16 mgmt, uint16 perf, uint256 assets, address receiver)
{
    setupVifiUSDCValidState(e);
    require(ghostVuPerfFeeBps16 == 0, "SCOPE: no performance fee; only the management fee accrues");
    require(ghostERC20TotalSupply256[_VifiUSDC] != 0, "SCOPE: shares live");
    require(assets > 0, "SCOPE: a deposit of a positive amount");
    require(eStamp.block.timestamp == ghostVuLastFeeAccrual64 && eDep.block.timestamp == e.block.timestamp,
        "SCOPE: first at the fee stamp, second in the accrual's block");
    require(eStamp.msg.sender == eDep.msg.sender && eStamp.msg.value == 0 && eDep.msg.value == 0,
        "SCOPE: one depositor, no value sent");

    mathint navBefore = liveNav(e);
    mathint chargedBefore = ghostVuPendingFees256 + ghostMvCvlTU256;
    mathint billedBefore = chargedBefore * USDC_TO_WAD_VU_CVL() + ghostVuFeeDustWad256;
    saveVuTwoRunGhostsCVL();
    storage before = lastStorage;

    deposit@withrevert(eStamp, assets, receiver);
    bool returnedBefore = !lastReverted;
    putBackVuTwoRunGhostsCVL();

    setFees(e, entry, exit, mgmt, perf) at before;
    mathint charged = ghostVuPendingFees256 + ghostMvCvlTU256;
    mathint billed = charged * USDC_TO_WAD_VU_CVL() + ghostVuFeeDustWad256;
    mathint rise = (charged - chargedBefore) * USDC_TO_WAD_VU_CVL();
    bool capped = billed - billedBefore == navBefore && rise > navBefore
        && rise < navBefore + USDC_TO_WAD_VU_CVL();
    mathint navAfter = liveNav(e);

    deposit@withrevert(eDep, assets, receiver);
    bool refusedAfter = lastReverted;

    satisfy(capped && returnedBefore && navAfter == 0 && refusedAfter,
        "a capped dust accrual can leave a deposit refused");
}

// VU-RC-54a: at the fee stamp, before a capped dust accrual, the same deposit can return.
// NOTE: VU-RC-54's twin, its first half alone: the deposit's call is reached before the accrual.
rule rcVuADepositBeforeACappedDustAccrualCanReturn(env e, env eStamp, uint16 entry, uint16 exit, uint16 mgmt,
    uint16 perf, uint256 assets, address receiver)
{
    setupVifiUSDCValidState(e);
    require(ghostVuPerfFeeBps16 == 0, "SCOPE: no performance fee; only the management fee accrues");
    require(ghostERC20TotalSupply256[_VifiUSDC] != 0, "SCOPE: shares live");
    require(assets > 0, "SCOPE: a deposit of a positive amount");
    require(eStamp.block.timestamp == ghostVuLastFeeAccrual64 && eStamp.msg.value == 0,
        "SCOPE: the deposit at the fee stamp, no value sent");

    mathint navBefore = liveNav(e);
    mathint chargedBefore = ghostVuPendingFees256 + ghostMvCvlTU256;
    mathint billedBefore = chargedBefore * USDC_TO_WAD_VU_CVL() + ghostVuFeeDustWad256;
    saveVuTwoRunGhostsCVL();
    storage before = lastStorage;

    deposit@withrevert(eStamp, assets, receiver);
    bool returnedBefore = !lastReverted;
    putBackVuTwoRunGhostsCVL();

    setFees(e, entry, exit, mgmt, perf) at before;
    mathint charged = ghostVuPendingFees256 + ghostMvCvlTU256;
    mathint billed = charged * USDC_TO_WAD_VU_CVL() + ghostVuFeeDustWad256;
    mathint rise = (charged - chargedBefore) * USDC_TO_WAD_VU_CVL();
    bool capped = billed - billedBefore == navBefore && rise > navBefore
        && rise < navBefore + USDC_TO_WAD_VU_CVL();

    satisfy(capped && returnedBefore, "the deposit returns before the capped accrual");
}

// --- the first deposit under a gap ---

// A first deposit with every share burned and every refusal before the price check ruled out. A failed USDC pull
// is not a refusal here: the scene drops that path, so it never lets a deposit return.
function requireVuFirstDepositOpenCVL(env e, uint256 assets, address receiver) {
    require(ghostERC20TotalSupply256[_VifiUSDC] == 0, "SCOPE: every share burned");
    require(to_mathint(assets) >= MIN_FIRST_DEPOSIT_VU_CVL(), "SCOPE: a first deposit of at least one USDC");
    require(to_mathint(e.block.timestamp) >= ghostMvCvlPausedUntil256, "SCOPE: no pause in force");
    require(ghostMvCvlAycFrozenHeld256 == 0, "SCOPE: no venue frozen");
    require(ghostMvCvlResidual256 == 0, "SCOPE: no loss awaits its mark");
    require(!ghostVuCoreTerminationPending, "SCOPE: no termination pending");
    require(!ghostVifiKeeperMarkRefuses[ghostVifiKeeperMarkCalls], "SCOPE: the keeper's mark answers");
    require(e.msg.value == 0 && receiver != _VifiUSDC, "SCOPE: no value sent, the receiver not the vault");
}

// VU-RV-65: with no shares and a NAV under one unit short of debts, first deposits fail.
// NOTE: The gap is required, not built: no run of this file burns the shares after a capped accrual.
rule rvVuAFirstDepositUnderASubUnitGapIsRefused(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);
    requireVuFirstDepositOpenCVL(e, assets, receiver);
    mathint owed = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    require(MV_CVL_NAV_WAD() < owed && owed < MV_CVL_NAV_WAD() + USDC_TO_WAD_VU_CVL(),
        "SCOPE: the NAV short of what it owes by under one raw unit");

    deposit@withrevert(e, assets, receiver);

    assert(lastReverted, "a first deposit under a sub-unit gap returned");
}

// VU-RC-55: every share burned, every other refusal ruled out, a sub-unit NAV gap can hold.
rule rcVuASubUnitGapWithEveryShareBurnedCanBeHeld(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);
    requireVuFirstDepositOpenCVL(e, assets, receiver);
    mathint owed = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();

    satisfy(MV_CVL_NAV_WAD() < owed && owed < MV_CVL_NAV_WAD() + USDC_TO_WAD_VU_CVL(),
        "the sub-unit gap with every share burned is held");
}

// VU-RC-55a: with every share burned and the NAV covering all debts, a first deposit can return.
// NOTE: VU-RV-65's twin under the same premises: they leave the deposit's call able to return.
rule rcVuAFirstDepositWithNoGapCanReturn(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);
    requireVuFirstDepositOpenCVL(e, assets, receiver);
    mathint owed = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    require(MV_CVL_NAV_WAD() >= owed, "SCOPE: the NAV covers what it owes");

    deposit@withrevert(e, assets, receiver);

    satisfy(!lastReverted, "a first deposit returns with no gap");
}
