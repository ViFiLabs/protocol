// The vault's epoch clocks, fee clock and settlement epoch as its writers keep them, for every vault admitted run file.

// The relations the vault's writers hold among those fields, read on the storage mirrors over every epoch; the fee
// clock at or behind the call's time is a premise on the call's env.
function requireVifiUSDCAdmittedStart(env e) {
    requireVuUnopenedEpochsCarryNoClocks();
    requireVuEligibleOneCooldownPastTheCutoff();
    requireVuCutoffsStepADayOrMore();
    requireVuGapFitsTheStep();
    requireVuPricedEpochEligibleByTheFeeClock();
    requireVuFeeClockNotPastTheCall(e);
    requireVuFeeClockStampedPastZero();
    requireVuPricedSettlementEpochNotPaidWhole();
}

// Only the constructor (epoch one) and rollOpenEpoch (the epoch after the open one, which it then opens) write an
// epoch's cutoff and eligible time, so epoch zero and every epoch past the open one hold neither.
function requireVuUnopenedEpochsCarryNoClocks() {
    require(ghostVuEpochCutoffTime64[0] == 0 && ghostVuEpochEligibleTime64[0] == 0
            && (forall uint64 ep. ep > ghostVuEpochIndex64
                => ghostVuEpochCutoffTime64[ep] == 0 && ghostVuEpochEligibleTime64[ep] == 0),
        "SAFE: only the constructor and rollOpenEpoch write an epoch's clocks, at epoch one and at the next epoch");
}

// Both writers set the eligible time one cooldown past the cutoff, with the cooldown in force, which passed
// _checkEpochTiming in the constructor or in setEpochTiming: one to thirty days.
function requireVuEligibleOneCooldownPastTheCutoff() {
    require(forall uint64 ep. ep >= 1 && to_mathint(ep) <= ghostVuEpochIndex64
            => ghostVuEpochEligibleTime64[ep] - ghostVuEpochCutoffTime64[ep] >= MIN_EPOCH_PARAM_VU_CVL()
            && ghostVuEpochEligibleTime64[ep] - ghostVuEpochCutoffTime64[ep] <= MAX_EPOCH_PARAM_VU_CVL(),
        "SAFE: the constructor and rollOpenEpoch open an epoch eligible one cooldown past its cutoff, 1 to 30 days");
}

// The constructor sets epoch one's cutoff one length past the deploy time, and rollOpenEpoch the next cutoff a whole
// number of lengths, one at least, past the open one; _checkEpochTiming keeps a length a day at least.
function requireVuCutoffsStepADayOrMore() {
    require(forall uint64 ep. forall uint64 next. to_mathint(next) == ep + 1 && next <= ghostVuEpochIndex64
            => ghostVuEpochCutoffTime64[next] - ghostVuEpochCutoffTime64[ep] >= MIN_EPOCH_PARAM_VU_CVL(),
        "SAFE: each opened epoch's cutoff lies a day or more past the cutoff before it, epoch zero's being zero");
}

// The same two writers open an epoch with a cooldown no longer than the length in force (_checkEpochTiming), and
// its cutoff at least that length past the cutoff before it, so the gap fits the step.
function requireVuGapFitsTheStep() {
    require(forall uint64 ep. forall uint64 next. to_mathint(next) == ep + 1 && next <= ghostVuEpochIndex64
            => ghostVuEpochEligibleTime64[next] - ghostVuEpochCutoffTime64[next]
                <= ghostVuEpochCutoffTime64[next] - ghostVuEpochCutoffTime64[ep],
        "SAFE: an opened epoch's cooldown is at most the length in force, and its cutoff that far past the one before");
}

// Only fulfillEpoch prices an epoch, after it refuses one not yet eligible, and its fee accrual then stamps the fee
// clock with the call's time; every other accrual stamps a time no earlier.
function requireVuPricedEpochEligibleByTheFeeClock() {
    require(forall uint64 ep. ghostVuEpochFulfilled[ep] => ghostVuEpochEligibleTime64[ep] <= ghostVuLastFeeAccrual64,
        "SAFE: fulfillEpoch prices an epoch only once it is eligible, and its accrual then stamps the fee clock");
}

// The constructor and _accrueTimeFees stamp the fee clock with the block's time, and chain time does not go back.
function requireVuFeeClockNotPastTheCall(env e) {
    require(ghostVuLastFeeAccrual64 <= e.block.timestamp,
        "SAFE: the constructor and _accrueTimeFees stamp lastFeeAccrual with the block's time");
}

// The constructor stamps the fee clock with the deploy block's time, past zero on any chain, and every later stamp
// is a later block's time, so the clock is never zero, priced epoch or not.
function requireVuFeeClockStampedPastZero() {
    require(ghostVuLastFeeAccrual64 >= 1,
        "SAFE: the constructor stamps lastFeeAccrual with the deploy block's time, and later stamps never go back");
}

// _fund moves the settlement epoch past an epoch in the call that pays it whole, fulfillEpoch funds the epoch it
// prices before it returns, and _closeEpoch moves it past an epoch every share of which is claimed.
function requireVuPricedSettlementEpochNotPaidWhole() {
    require(forall uint64 ep. to_mathint(ep) == ghostVuSettlementEpoch64 && ghostVuEpochFulfilled[ep]
            => ghostVuEpochPaid256[ep] < ghostVuEpochObligation256[ep],
        "SAFE: _fund moves the settlement epoch past an epoch in the same call that pays it whole");
}
