import "../../../../shared/tokens/erc20.spec";

// SAFE: the permit nonces stay unmirrored: no property reads them, and permit runs on their real storage.

// --- Slots 0 to 2: the share ledger, mirrored by the token model keyed by _VifiUSDC ---

// The share code refuses the zero address on every mint, burn and transfer leg, so no write reaches the zero
// row and the write side takes the strict account set; a read naming the zero address stays reachable.
hook Sload uint256 val _VifiUSDC._balances[KEY address a] {
    require(ERC20_ACCOUNT_BOUNDS_OR_ZERO(_VifiUSDC, a), "UNSAFE: the account is zero or in the bounded account set");
    require(require_uint256(ghostERC20Balances128[_VifiUSDC][a]) == val,
        "SAFE: binds the read to the holder's share balance");
    ghostERC20AccountAccessed[_VifiUSDC][a] = true;
}

// SAFE: a CVL aggregate of hooked rows, not a mirror of a stored total.
persistent ghost mathint ghostVuShareBalanceTotal {
    init_state axiom ghostVuShareBalanceTotal == 0;
}

hook Sstore _VifiUSDC._balances[KEY address a] uint256 val {
    require(ERC20_ACCOUNT_BOUNDS(_VifiUSDC, a), "UNSAFE: the account is in the bounded account set");
    ghostVuShareBalanceTotal = ghostVuShareBalanceTotal + val - ghostERC20Balances128[_VifiUSDC][a];
    ghostERC20Balances128[_VifiUSDC][a] = val;
    ghostERC20AccountAccessed[_VifiUSDC][a] = true;
}

hook Sload uint256 val _VifiUSDC._allowances[KEY address owner][KEY address spender] {
    require(require_uint256(ghostERC20Allowances256[_VifiUSDC][owner][spender]) == val,
        "SAFE: binds the read to the share allowance");
}

hook Sstore _VifiUSDC._allowances[KEY address owner][KEY address spender] uint256 val {
    ghostERC20Allowances256[_VifiUSDC][owner][spender] = val;
}

hook Sload uint256 val _VifiUSDC._totalSupply {
    require(require_uint256(ghostERC20TotalSupply256[_VifiUSDC]) == val, "SAFE: binds the read to the share supply");
}

hook Sstore _VifiUSDC._totalSupply uint256 val {
    ghostERC20TotalSupply256[_VifiUSDC] = val;
}

// --- Slot 8: operators ---

persistent ghost mapping(address => mapping(address => bool)) ghostVuOperators {
    init_state axiom forall address c. forall address o. !ghostVuOperators[c][o];
}

hook Sload bool val _VifiUSDC.operators[KEY address c][KEY address o] {
    require(ghostVuOperators[c][o] == val, "SAFE: binds the read to the controller's operator approval");
}

hook Sstore _VifiUSDC.operators[KEY address c][KEY address o] bool val {
    ghostVuOperators[c][o] = val;
}

// --- Slot 9: { epochIndex, settlementEpoch, cooldown, epochLength } ---

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostVuEpochIndex64 {
    init_state axiom ghostVuEpochIndex64 == 0;
    axiom ghostVuEpochIndex64 >= 0 && ghostVuEpochIndex64 <= max_uint64;
}

hook Sload uint64 val _VifiUSDC.epochIndex {
    require(require_uint64(ghostVuEpochIndex64) == val, "SAFE: binds the read to the open epoch");
}

hook Sstore _VifiUSDC.epochIndex uint64 val {
    ghostVuEpochIndex64 = val;
}

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostVuSettlementEpoch64 {
    init_state axiom ghostVuSettlementEpoch64 == 0;
    axiom ghostVuSettlementEpoch64 >= 0 && ghostVuSettlementEpoch64 <= max_uint64;
}

hook Sload uint64 val _VifiUSDC.settlementEpoch {
    require(require_uint64(ghostVuSettlementEpoch64) == val, "SAFE: binds the read to the settlement epoch");
}

hook Sstore _VifiUSDC.settlementEpoch uint64 val {
    ghostVuSettlementEpoch64 = val;
}

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostVuCooldown64 {
    init_state axiom ghostVuCooldown64 == 0;
    axiom ghostVuCooldown64 >= 0 && ghostVuCooldown64 <= max_uint64;
}

hook Sload uint64 val _VifiUSDC.cooldown {
    require(require_uint64(ghostVuCooldown64) == val, "SAFE: binds the read to the cooldown");
}

hook Sstore _VifiUSDC.cooldown uint64 val {
    ghostVuCooldown64 = val;
}

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostVuEpochLength64 {
    init_state axiom ghostVuEpochLength64 == 0;
    axiom ghostVuEpochLength64 >= 0 && ghostVuEpochLength64 <= max_uint64;
}

hook Sload uint64 val _VifiUSDC.epochLength {
    require(require_uint64(ghostVuEpochLength64) == val, "SAFE: binds the read to the epoch length");
}

hook Sstore _VifiUSDC.epochLength uint64 val {
    ghostVuEpochLength64 = val;
}

// --- Slot 10: outstandingObligation ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostVuOutstandingObligation256 {
    init_state axiom ghostVuOutstandingObligation256 == 0;
    axiom ghostVuOutstandingObligation256 >= 0 && ghostVuOutstandingObligation256 <= max_uint256;
}

hook Sload uint256 val _VifiUSDC.outstandingObligation {
    require(require_uint256(ghostVuOutstandingObligation256) == val,
        "SAFE: binds the read to what priced epochs still owe");
}

hook Sstore _VifiUSDC.outstandingObligation uint256 val {
    ghostVuOutstandingObligation256 = val;
}

// --- Slots 11 to 15: epochs, requested, claimed, controllerEpochs, claimHead ---

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mapping(uint64 => mathint) ghostVuEpochCutoffTime64 {
    init_state axiom forall uint64 e. ghostVuEpochCutoffTime64[e] == 0;
    axiom forall uint64 e. ghostVuEpochCutoffTime64[e] >= 0 && ghostVuEpochCutoffTime64[e] <= max_uint64;
}

hook Sload uint64 val _VifiUSDC.epochs[KEY uint64 e].cutoffTime {
    require(require_uint64(ghostVuEpochCutoffTime64[e]) == val, "SAFE: binds the read to the epoch's cutoff");
}

hook Sstore _VifiUSDC.epochs[KEY uint64 e].cutoffTime uint64 val {
    ghostVuEpochCutoffTime64[e] = val;
}

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mapping(uint64 => mathint) ghostVuEpochEligibleTime64 {
    init_state axiom forall uint64 e. ghostVuEpochEligibleTime64[e] == 0;
    axiom forall uint64 e. ghostVuEpochEligibleTime64[e] >= 0 && ghostVuEpochEligibleTime64[e] <= max_uint64;
}

hook Sload uint64 val _VifiUSDC.epochs[KEY uint64 e].eligibleTime {
    require(require_uint64(ghostVuEpochEligibleTime64[e]) == val,
        "SAFE: binds the read to the epoch's earliest fulfilment");
}

hook Sstore _VifiUSDC.epochs[KEY uint64 e].eligibleTime uint64 val {
    ghostVuEpochEligibleTime64[e] = val;
}

persistent ghost mapping(uint64 => bool) ghostVuEpochFulfilled {
    init_state axiom forall uint64 e. !ghostVuEpochFulfilled[e];
}

hook Sload bool val _VifiUSDC.epochs[KEY uint64 e].fulfilled {
    require(ghostVuEpochFulfilled[e] == val, "SAFE: binds the read to whether the epoch is priced");
}

hook Sstore _VifiUSDC.epochs[KEY uint64 e].fulfilled bool val {
    mathint unpricedBefore = VU_EPOCH_UNPRICED_SHARES(e);
    mathint owedBefore = VU_EPOCH_OPEN_OBLIGATION(e);
    mathint reservedBefore = VU_EPOCH_OPEN_RESERVATION(e);
    ghostVuEpochFulfilled[e] = val;
    ghostVuUnpricedSharesSum = ghostVuUnpricedSharesSum + VU_EPOCH_UNPRICED_SHARES(e) - unpricedBefore;
    ghostVuOpenObligationSum = ghostVuOpenObligationSum + VU_EPOCH_OPEN_OBLIGATION(e) - owedBefore;
    ghostVuOpenReservationSum = ghostVuOpenReservationSum + VU_EPOCH_OPEN_RESERVATION(e) - reservedBefore;
    ghostVuReservationTerm[e] = VU_OPEN_RESERVATION_TERM(e);
}

// SAFE: the axioms restate the width of the uint16 field this ghost mirrors.
persistent ghost mapping(uint64 => mathint) ghostVuEpochExitFeeBps16 {
    init_state axiom forall uint64 e. ghostVuEpochExitFeeBps16[e] == 0;
    axiom forall uint64 e. ghostVuEpochExitFeeBps16[e] >= 0 && ghostVuEpochExitFeeBps16[e] <= max_uint16;
}

hook Sload uint16 val _VifiUSDC.epochs[KEY uint64 e].exitFeeBps {
    require(require_uint16(ghostVuEpochExitFeeBps16[e]) == val,
        "SAFE: binds the read to the exit fee the epoch is charged at fulfilment");
}

hook Sstore _VifiUSDC.epochs[KEY uint64 e].exitFeeBps uint16 val {
    ghostVuEpochExitFeeBps16[e] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(uint64 => mathint) ghostVuEpochSharesRequested256 {
    init_state axiom forall uint64 e. ghostVuEpochSharesRequested256[e] == 0;
    axiom forall uint64 e. ghostVuEpochSharesRequested256[e] >= 0 && ghostVuEpochSharesRequested256[e] <= max_uint256;
}

hook Sload uint256 val _VifiUSDC.epochs[KEY uint64 e].sharesRequested {
    require(require_uint256(ghostVuEpochSharesRequested256[e]) == val,
        "SAFE: binds the read to the shares escrowed into the epoch");
}

hook Sstore _VifiUSDC.epochs[KEY uint64 e].sharesRequested uint256 val {
    mathint unpricedBefore = VU_EPOCH_UNPRICED_SHARES(e);
    mathint owedBefore = VU_EPOCH_OPEN_OBLIGATION(e);
    mathint reservedBefore = VU_EPOCH_OPEN_RESERVATION(e);
    ghostVuEpochSharesRequested256[e] = val;
    ghostVuUnpricedSharesSum = ghostVuUnpricedSharesSum + VU_EPOCH_UNPRICED_SHARES(e) - unpricedBefore;
    ghostVuOpenObligationSum = ghostVuOpenObligationSum + VU_EPOCH_OPEN_OBLIGATION(e) - owedBefore;
    ghostVuOpenReservationSum = ghostVuOpenReservationSum + VU_EPOCH_OPEN_RESERVATION(e) - reservedBefore;
    ghostVuReservationTerm[e] = VU_OPEN_RESERVATION_TERM(e);
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(uint64 => mathint) ghostVuEpochPE256 {
    init_state axiom forall uint64 e. ghostVuEpochPE256[e] == 0;
    axiom forall uint64 e. ghostVuEpochPE256[e] >= 0 && ghostVuEpochPE256[e] <= max_uint256;
}

hook Sload uint256 val _VifiUSDC.epochs[KEY uint64 e].pE {
    require(require_uint256(ghostVuEpochPE256[e]) == val, "SAFE: binds the read to the epoch's price");
}

hook Sstore _VifiUSDC.epochs[KEY uint64 e].pE uint256 val {
    ghostVuEpochPE256[e] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(uint64 => mathint) ghostVuEpochObligation256 {
    init_state axiom forall uint64 e. ghostVuEpochObligation256[e] == 0;
    axiom forall uint64 e. ghostVuEpochObligation256[e] >= 0 && ghostVuEpochObligation256[e] <= max_uint256;
}

hook Sload uint256 val _VifiUSDC.epochs[KEY uint64 e].obligation {
    require(require_uint256(ghostVuEpochObligation256[e]) == val, "SAFE: binds the read to what the epoch owes");
}

hook Sstore _VifiUSDC.epochs[KEY uint64 e].obligation uint256 val {
    mathint owedBefore = VU_EPOCH_OPEN_OBLIGATION(e);
    ghostVuEpochObligation256[e] = val;
    ghostVuOpenObligationSum = ghostVuOpenObligationSum + VU_EPOCH_OPEN_OBLIGATION(e) - owedBefore;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(uint64 => mathint) ghostVuEpochPaid256 {
    init_state axiom forall uint64 e. ghostVuEpochPaid256[e] == 0;
    axiom forall uint64 e. ghostVuEpochPaid256[e] >= 0 && ghostVuEpochPaid256[e] <= max_uint256;
}

hook Sload uint256 val _VifiUSDC.epochs[KEY uint64 e].paid {
    require(require_uint256(ghostVuEpochPaid256[e]) == val,
        "SAFE: binds the read to what the core reserved for the epoch");
}

hook Sstore _VifiUSDC.epochs[KEY uint64 e].paid uint256 val {
    mathint reservedBefore = VU_EPOCH_OPEN_RESERVATION(e);
    ghostVuEpochPaid256[e] = val;
    ghostVuOpenReservationSum = ghostVuOpenReservationSum + VU_EPOCH_OPEN_RESERVATION(e) - reservedBefore;
    ghostVuReservationTerm[e] = VU_OPEN_RESERVATION_TERM(e);
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(uint64 => mapping(address => mathint)) ghostVuRequested256 {
    init_state axiom forall uint64 e. forall address c. ghostVuRequested256[e][c] == 0;
    axiom forall uint64 e. forall address c. ghostVuRequested256[e][c] >= 0 && ghostVuRequested256[e][c] <= max_uint256;
}

// SAFE: a CVL aggregate of hooked rows, not a mirror of a stored total.
persistent ghost mapping(uint64 => mathint) ghostVuRequestedTotal {
    init_state axiom forall uint64 e. ghostVuRequestedTotal[e] == 0;
}

hook Sload uint256 val _VifiUSDC.requested[KEY uint64 e][KEY address c] {
    require(require_uint256(ghostVuRequested256[e][c]) == val,
        "SAFE: binds the read to the shares the controller requested in the epoch");
}

hook Sstore _VifiUSDC.requested[KEY uint64 e][KEY address c] uint256 val {
    ghostVuRequestedTotal[e] = ghostVuRequestedTotal[e] + val - ghostVuRequested256[e][c];
    ghostVuRequested256[e][c] = val;
    ghostVuUnclaimed[e][c] = val > ghostVuClaimed256[e][c] ? val - ghostVuClaimed256[e][c] : 0;
}

// Every controller: the total covers all addresses, no controller set.
definition VU_REQUESTED_SUM(uint64 e) returns mathint = ghostVuRequestedTotal[e];

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(uint64 => mapping(address => mathint)) ghostVuClaimed256 {
    init_state axiom forall uint64 e. forall address c. ghostVuClaimed256[e][c] == 0;
    axiom forall uint64 e. forall address c. ghostVuClaimed256[e][c] >= 0 && ghostVuClaimed256[e][c] <= max_uint256;
}

// SAFE: a CVL aggregate of hooked rows, not a mirror of a stored total.
persistent ghost mapping(uint64 => mathint) ghostVuClaimedTotal {
    init_state axiom forall uint64 e. ghostVuClaimedTotal[e] == 0;
}

hook Sload uint256 val _VifiUSDC.claimed[KEY uint64 e][KEY address c] {
    require(require_uint256(ghostVuClaimed256[e][c]) == val,
        "SAFE: binds the read to the shares the controller claimed or discharged in the epoch");
}

hook Sstore _VifiUSDC.claimed[KEY uint64 e][KEY address c] uint256 val {
    ghostVuClaimedTotal[e] = ghostVuClaimedTotal[e] + val - ghostVuClaimed256[e][c];
    ghostVuClaimed256[e][c] = val;
    ghostVuUnclaimed[e][c] = ghostVuRequested256[e][c] > val ? ghostVuRequested256[e][c] - val : 0;
}

// Every controller: the total covers all addresses, no controller set.
definition VU_CLAIMED_SUM(uint64 e) returns mathint = ghostVuClaimedTotal[e];

// SAFE: a CVL row of the two hooked rows above, what the controller requested and has not claimed, never below zero.
persistent ghost mapping(uint64 => mapping(address => mathint)) ghostVuUnclaimed {
    init_state axiom forall uint64 e. forall address c. ghostVuUnclaimed[e][c] == 0;
    // Each epoch's sum over every controller is its own value, which the per row axiom does not pin at the start.
    init_state axiom forall uint64 e. (usum address c. ghostVuUnclaimed[e][c]) == 0;
}

// Every controller: the rows are summed over all addresses, no controller set.
definition VU_UNCLAIMED_SUM(uint64 e) returns mathint = (usum address c. ghostVuUnclaimed[e][c]);

persistent ghost mapping(address => mathint) ghostVuControllerEpochsLength {
    init_state axiom forall address c. ghostVuControllerEpochsLength[c] == 0;
    // SAFE: the axiom restates the width of the uint256 length this ghost mirrors.
    axiom forall address c. ghostVuControllerEpochsLength[c] >= 0 && ghostVuControllerEpochsLength[c] <= max_uint256;
    // SAFE: a list the vault only appends to never writes an entry past its length.
    axiom forall address c. forall uint256 i.
        i >= ghostVuControllerEpochsLength[c] => ghostVuControllerEpochsElements[c][i] == 0;
}

// SAFE: the axioms restate the width of the uint64 entries this ghost mirrors.
persistent ghost mapping(address => mapping(uint256 => mathint)) ghostVuControllerEpochsElements {
    init_state axiom forall address c. forall uint256 i. ghostVuControllerEpochsElements[c][i] == 0;
    axiom forall address c. forall uint256 i.
        ghostVuControllerEpochsElements[c][i] >= 0 && ghostVuControllerEpochsElements[c][i] <= max_uint64;
}

hook Sload uint256 val _VifiUSDC.controllerEpochs[KEY address c].(offset 0) {
    require(require_uint256(ghostVuControllerEpochsLength[c]) == val,
        "SAFE: binds the read to the length of the controller's epoch list");
}

hook Sstore _VifiUSDC.controllerEpochs[KEY address c].(offset 0) uint256 val {
    ghostVuControllerEpochsLength[c] = val;
}

hook Sload uint64 val _VifiUSDC.controllerEpochs[KEY address c][INDEX uint256 i] {
    require(require_uint64(ghostVuControllerEpochsElements[c][i]) == val,
        "SAFE: binds the read to the entry of the controller's epoch list");
}

hook Sstore _VifiUSDC.controllerEpochs[KEY address c][INDEX uint256 i] uint64 val {
    ghostVuControllerEpochsElements[c][i] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostVuClaimHead256 {
    init_state axiom forall address c. ghostVuClaimHead256[c] == 0;
    axiom forall address c. ghostVuClaimHead256[c] >= 0 && ghostVuClaimHead256[c] <= max_uint256;
}

hook Sload uint256 val _VifiUSDC.claimHead[KEY address c] {
    require(require_uint256(ghostVuClaimHead256[c]) == val, "SAFE: binds the read to the controller's claim cursor");
}

hook Sstore _VifiUSDC.claimHead[KEY address c] uint256 val {
    ghostVuClaimHead256[c] = val;
}

// --- Slot 16: epochQueued ---

persistent ghost mapping(uint64 => mapping(address => bool)) ghostVuEpochQueued {
    init_state axiom forall uint64 e. forall address c. !ghostVuEpochQueued[e][c];
}

hook Sload bool val _VifiUSDC.epochQueued[KEY uint64 e][KEY address c] {
    require(ghostVuEpochQueued[e][c] == val, "SAFE: binds the read to whether the epoch is in the controller's list");
}

hook Sstore _VifiUSDC.epochQueued[KEY uint64 e][KEY address c] bool val {
    ghostVuEpochQueued[e][c] = val;
}

// --- Slot 17: { entryFeeBps, exitFeeBps, mgmtFeeBps, perfFeeBps } ---

// SAFE: the axioms restate the width of the uint16 field this ghost mirrors.
persistent ghost mathint ghostVuEntryFeeBps16 {
    init_state axiom ghostVuEntryFeeBps16 == 0;
    axiom ghostVuEntryFeeBps16 >= 0 && ghostVuEntryFeeBps16 <= max_uint16;
}

hook Sload uint16 val _VifiUSDC.entryFeeBps {
    require(require_uint16(ghostVuEntryFeeBps16) == val, "SAFE: binds the read to the entry fee");
}

hook Sstore _VifiUSDC.entryFeeBps uint16 val {
    ghostVuEntryFeeBps16 = val;
}

// SAFE: the axioms restate the width of the uint16 field this ghost mirrors.
persistent ghost mathint ghostVuExitFeeBps16 {
    init_state axiom ghostVuExitFeeBps16 == 0;
    axiom ghostVuExitFeeBps16 >= 0 && ghostVuExitFeeBps16 <= max_uint16;
}

hook Sload uint16 val _VifiUSDC.exitFeeBps {
    require(require_uint16(ghostVuExitFeeBps16) == val, "SAFE: binds the read to the exit fee");
}

hook Sstore _VifiUSDC.exitFeeBps uint16 val {
    ghostVuExitFeeBps16 = val;
}

// SAFE: the axioms restate the width of the uint16 field this ghost mirrors.
persistent ghost mathint ghostVuMgmtFeeBps16 {
    init_state axiom ghostVuMgmtFeeBps16 == 0;
    axiom ghostVuMgmtFeeBps16 >= 0 && ghostVuMgmtFeeBps16 <= max_uint16;
}

hook Sload uint16 val _VifiUSDC.mgmtFeeBps {
    require(require_uint16(ghostVuMgmtFeeBps16) == val, "SAFE: binds the read to the management fee");
}

hook Sstore _VifiUSDC.mgmtFeeBps uint16 val {
    ghostVuMgmtFeeBps16 = val;
}

// SAFE: the axioms restate the width of the uint16 field this ghost mirrors.
persistent ghost mathint ghostVuPerfFeeBps16 {
    init_state axiom ghostVuPerfFeeBps16 == 0;
    axiom ghostVuPerfFeeBps16 >= 0 && ghostVuPerfFeeBps16 <= max_uint16;
}

hook Sload uint16 val _VifiUSDC.perfFeeBps {
    require(require_uint16(ghostVuPerfFeeBps16) == val, "SAFE: binds the read to the performance fee");
}

hook Sstore _VifiUSDC.perfFeeBps uint16 val {
    ghostVuPerfFeeBps16 = val;
}

// --- Slot 18: highWaterMark ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostVuHighWaterMark256 {
    init_state axiom ghostVuHighWaterMark256 == 0;
    axiom ghostVuHighWaterMark256 >= 0 && ghostVuHighWaterMark256 <= max_uint256;
}

hook Sload uint256 val _VifiUSDC.highWaterMark {
    require(require_uint256(ghostVuHighWaterMark256) == val, "SAFE: binds the read to the high water mark");
}

hook Sstore _VifiUSDC.highWaterMark uint256 val {
    ghostVuHighWaterMark256 = val;
}

// --- Slot 19: lastFeeAccrual ---

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostVuLastFeeAccrual64 {
    init_state axiom ghostVuLastFeeAccrual64 == 0;
    axiom ghostVuLastFeeAccrual64 >= 0 && ghostVuLastFeeAccrual64 <= max_uint64;
}

hook Sload uint64 val _VifiUSDC.lastFeeAccrual {
    require(require_uint64(ghostVuLastFeeAccrual64) == val, "SAFE: binds the read to the last time fee accrual");
}

hook Sstore _VifiUSDC.lastFeeAccrual uint64 val {
    ghostVuLastFeeAccrual64 = val;
}

// --- Slots 20 and 21: epochClaimedShares, epochDelivered ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(uint64 => mathint) ghostVuEpochClaimedShares256 {
    init_state axiom forall uint64 e. ghostVuEpochClaimedShares256[e] == 0;
    axiom forall uint64 e. ghostVuEpochClaimedShares256[e] >= 0 && ghostVuEpochClaimedShares256[e] <= max_uint256;
}

// SAFE: counts the writes that change an epoch's claimed shares (its claim payouts and dust discharges), from zero.
persistent ghost mapping(uint64 => mathint) ghostVuEpochPayouts {
    init_state axiom forall uint64 e. ghostVuEpochPayouts[e] == 0;
}

hook Sload uint256 val _VifiUSDC.epochClaimedShares[KEY uint64 e] {
    require(require_uint256(ghostVuEpochClaimedShares256[e]) == val,
        "SAFE: binds the read to the shares claimed or discharged in the epoch");
}

hook Sstore _VifiUSDC.epochClaimedShares[KEY uint64 e] uint256 val {
    mathint owedBefore = VU_EPOCH_OPEN_OBLIGATION(e);
    mathint reservedBefore = VU_EPOCH_OPEN_RESERVATION(e);
    if (to_mathint(val) != ghostVuEpochClaimedShares256[e]) { ghostVuEpochPayouts[e] = ghostVuEpochPayouts[e] + 1; }
    ghostVuEpochClaimedShares256[e] = val;
    ghostVuOpenObligationSum = ghostVuOpenObligationSum + VU_EPOCH_OPEN_OBLIGATION(e) - owedBefore;
    ghostVuOpenReservationSum = ghostVuOpenReservationSum + VU_EPOCH_OPEN_RESERVATION(e) - reservedBefore;
    ghostVuReservationTerm[e] = VU_OPEN_RESERVATION_TERM(e);
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(uint64 => mathint) ghostVuEpochDelivered256 {
    init_state axiom forall uint64 e. ghostVuEpochDelivered256[e] == 0;
    axiom forall uint64 e. ghostVuEpochDelivered256[e] >= 0 && ghostVuEpochDelivered256[e] <= max_uint256;
}

hook Sload uint256 val _VifiUSDC.epochDelivered[KEY uint64 e] {
    require(require_uint256(ghostVuEpochDelivered256[e]) == val,
        "SAFE: binds the read to the USDC paid out of the epoch");
}

hook Sstore _VifiUSDC.epochDelivered[KEY uint64 e] uint256 val {
    mathint owedBefore = VU_EPOCH_OPEN_OBLIGATION(e);
    mathint reservedBefore = VU_EPOCH_OPEN_RESERVATION(e);
    ghostVuEpochDelivered256[e] = val;
    ghostVuOpenObligationSum = ghostVuOpenObligationSum + VU_EPOCH_OPEN_OBLIGATION(e) - owedBefore;
    ghostVuOpenReservationSum = ghostVuOpenReservationSum + VU_EPOCH_OPEN_RESERVATION(e) - reservedBefore;
    ghostVuReservationTerm[e] = VU_OPEN_RESERVATION_TERM(e);
}

// --- Derived epoch sums, kept by the hooks of every field in their condition and summand ---

// Whether a priced epoch still has shares left to claim or discharge.
definition VU_EPOCH_OPEN(uint64 e) returns bool =
    ghostVuEpochFulfilled[e] && ghostVuEpochClaimedShares256[e] < ghostVuEpochSharesRequested256[e];

// An unpriced epoch's escrowed shares; zero once priced.
definition VU_EPOCH_UNPRICED_SHARES(uint64 e) returns mathint =
    ghostVuEpochFulfilled[e] ? 0 : ghostVuEpochSharesRequested256[e];

// What an open epoch still owes its claimants; zero for an epoch not open.
definition VU_EPOCH_OPEN_OBLIGATION(uint64 e) returns mathint =
    VU_EPOCH_OPEN(e) ? ghostVuEpochObligation256[e] - ghostVuEpochDelivered256[e] : 0;

// What the core still holds reserved for an open epoch; zero for an epoch not open.
definition VU_EPOCH_OPEN_RESERVATION(uint64 e) returns mathint =
    VU_EPOCH_OPEN(e) ? ghostVuEpochPaid256[e] - ghostVuEpochDelivered256[e] : 0;

// The three sums over every epoch: each hook above moves a sum by the change of its epoch's term, the term read
// from the mirrors before and after the write. The start state has every term zero.
persistent ghost mathint ghostVuUnpricedSharesSum {
    init_state axiom ghostVuUnpricedSharesSum == 0;
}

persistent ghost mathint ghostVuOpenObligationSum {
    init_state axiom ghostVuOpenObligationSum == 0;
}

persistent ghost mathint ghostVuOpenReservationSum {
    init_state axiom ghostVuOpenReservationSum == 0;
}

// SAFE: per epoch, the open reservation clamped at zero, kept by the reservation hooks
persistent ghost mapping(uint64 => mathint) ghostVuReservationTerm {
    init_state axiom forall uint64 e. ghostVuReservationTerm[e] == 0;
    // The sum over every epoch is its own value, which the per row axiom does not pin at the start.
    init_state axiom (usum uint64 e. ghostVuReservationTerm[e]) == 0;
}

// An open epoch's reservation, never below zero (it is zero for an epoch not open).
definition VU_OPEN_RESERVATION_TERM(uint64 e) returns mathint =
    VU_EPOCH_OPEN_RESERVATION(e) > 0 ? VU_EPOCH_OPEN_RESERVATION(e) : 0;

// Every epoch: the terms are summed over all epochs, no epoch set.
definition VU_OPEN_RESERVATION_USUM() returns mathint = (usum uint64 e. ghostVuReservationTerm[e]);

// --- Slot 22: pendingFees ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostVuPendingFees256 {
    init_state axiom ghostVuPendingFees256 == 0;
    axiom ghostVuPendingFees256 >= 0 && ghostVuPendingFees256 <= max_uint256;
}

hook Sload uint256 val _VifiUSDC.pendingFees {
    require(require_uint256(ghostVuPendingFees256) == val, "SAFE: binds the read to the fees not yet booked");
}

hook Sstore _VifiUSDC.pendingFees uint256 val {
    ghostVuPendingFees256 = val;
}

// --- Slot 23: feeDustWad ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostVuFeeDustWad256 {
    init_state axiom ghostVuFeeDustWad256 == 0;
    axiom ghostVuFeeDustWad256 >= 0 && ghostVuFeeDustWad256 <= max_uint256;
}

hook Sload uint256 val _VifiUSDC.feeDustWad {
    require(require_uint256(ghostVuFeeDustWad256) == val, "SAFE: binds the read to the time fee remainder");
}

hook Sstore _VifiUSDC.feeDustWad uint256 val {
    ghostVuFeeDustWad256 = val;
}

// --- Values at the start of the call, for the cursors and marks that never move back ---

// SAFE: the axioms restate the width of the uint64 field this ghost records.
persistent ghost mathint ghostVuEpochIndexAtStart64 {
    init_state axiom ghostVuEpochIndexAtStart64 == 0;
    axiom ghostVuEpochIndexAtStart64 >= 0 && ghostVuEpochIndexAtStart64 <= max_uint64;
}

// SAFE: the axioms restate the width of the uint64 field this ghost records.
persistent ghost mathint ghostVuSettlementEpochAtStart64 {
    init_state axiom ghostVuSettlementEpochAtStart64 == 0;
    axiom ghostVuSettlementEpochAtStart64 >= 0 && ghostVuSettlementEpochAtStart64 <= max_uint64;
}

// SAFE: the axioms restate the width of the uint256 field this ghost records.
persistent ghost mathint ghostVuHighWaterMarkAtStart256 {
    init_state axiom ghostVuHighWaterMarkAtStart256 == 0;
    axiom ghostVuHighWaterMarkAtStart256 >= 0 && ghostVuHighWaterMarkAtStart256 <= max_uint256;
}

// SAFE: the axioms restate the width of the uint64 field this ghost records.
persistent ghost mathint ghostVuLastFeeAccrualAtStart64 {
    init_state axiom ghostVuLastFeeAccrualAtStart64 == ghostVuLastFeeAccrual64;
    axiom ghostVuLastFeeAccrualAtStart64 >= 0 && ghostVuLastFeeAccrualAtStart64 <= max_uint64;
}
