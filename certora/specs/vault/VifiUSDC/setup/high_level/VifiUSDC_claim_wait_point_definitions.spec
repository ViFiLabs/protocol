// A priced epoch funded in part, two holders with a claim each, and a venue loss of 4,399.999999 USDC not booked yet.

import "../core/VifiUSDC_solo.spec";

// The shares bought with 145,000 and 55,000 USDC less the 0.25% entry fee, 18 decimals; all of them are queued.
definition VU_WAIT_CLAIMANT_SHARES() returns mathint = 144637500000000000000000;
definition VU_WAIT_OTHER_SHARES() returns mathint = 54862500000000000000000;

// What the epoch owes after the 0.25% exit fee, and the part of it reserved so far, raw USDC.
definition VU_WAIT_OBLIGATION() returns mathint = 199116926404;
definition VU_WAIT_FUNDED() returns mathint = 130099999999;

// The core's float and the loss no mark has booked: the float is the reservation and the loss, to the unit.
definition VU_WAIT_FLOAT() returns mathint = 134499999998;
definition VU_WAIT_LOSS() returns mathint = 4399999999;

// The manager's purse, which holds the two entry fees, and the exit fee, still queued.
definition VU_WAIT_PURSE() returns mathint = 500000000;
definition VU_WAIT_EXIT_FEE() returns mathint = 499039916;

// The two venues' worth, 105,600 and 9,959.999999 USDC, and the USDC the core keeps idle.
definition VU_WAIT_IN_VENUES() returns mathint = 115559999999;
definition VU_WAIT_IDLE() returns mathint = 90040000000;

// What each holder can claim at the start, in shares, and the USDC the first one's whole claim pays.
definition VU_WAIT_CLAIMANT_CAN_CLAIM() returns mathint = 94503963523802899791570;
definition VU_WAIT_OTHER_CAN_CLAIM() returns mathint = 35846330991787306817492;
definition VU_WAIT_CLAIM_ASSETS() returns mathint = 94322499999;

// The vault on the client's launch settings, one hour after its first epoch was priced and funded in part.
function vuWaitVault(env e) {
    // (config: config.toml vault_fees.entry_bps, vault_fees.exit_bps, vault_fees.management_bps)
    require(ghostVuEntryFeeBps16 == 25 && ghostVuExitFeeBps16 == 25 && ghostVuMgmtFeeBps16 == 0
        && ghostVuPerfFeeBps16 == 0, // (config: config.toml vault_fees.performance_bps)
        "SCOPE: the entry and exit fees of 0.25% and no time fee, as the deployment's config sets");
    // (config: config.toml vault_epochs.cooldown_seconds, vault_epochs.epoch_length_seconds)
    require(ghostVuCooldown64 == 604800 && ghostVuEpochLength64 == 1209600,
        "SCOPE: the cooldown of 7 days and the epoch of 14, as the deployment's config sets");
    require(e.block.timestamp == 1796605200 && ghostVuLastFeeAccrual64 == 1796601600,
        "SCOPE: one hour after the pricing, which ran as soon as the cooldown ended");
    require(ghostVuEpochIndex64 == 2 && ghostVuSettlementEpoch64 == 1,
        "SCOPE: the pricing opened epoch two, and epoch one is not funded in full yet");
    require(ghostVuHighWaterMark256 == 1000000000000000000 && ghostVuPendingFees256 == VU_WAIT_EXIT_FEE()
        && ghostVuFeeDustWad256 == 0,
        "SCOPE: every share bought at one dollar, the exit fee queued behind the holders' claims");
    require(ghostVuOutstandingObligation256 == VU_WAIT_OBLIGATION(),
        "SCOPE: the epoch's whole debt is still owed");
}

// Epoch one, priced, funded in part and not claimed yet, and epoch two, which nobody has joined.
function vuWaitEpochs() {
    require(ghostVuEpochCutoffTime64[1] == 1795996800 && ghostVuEpochEligibleTime64[1] == 1796601600
        && ghostVuEpochCutoffTime64[2] == 1797206400 && ghostVuEpochEligibleTime64[2] == 1797811200,
        "SCOPE: the two epochs' deadlines, fourteen days apart, counted from the deployment");
    require(ghostVuEpochFulfilled[1] && ghostVuEpochExitFeeBps16[1] == 25
        && ghostVuEpochSharesRequested256[1] == VU_WAIT_CLAIMANT_SHARES() + VU_WAIT_OTHER_SHARES()
        && ghostVuEpochPE256[1] == 1000581284817039692,
        "SCOPE: epoch one holds every share, priced at 1.000581 USDC on the core's exit-value NAV");
    require(ghostVuEpochObligation256[1] == VU_WAIT_OBLIGATION() && ghostVuEpochPaid256[1] == VU_WAIT_FUNDED()
        && ghostVuEpochClaimedShares256[1] == 0 && ghostVuEpochDelivered256[1] == 0,
        "SCOPE: epoch one's debt after the exit fee, a part of it reserved and none of it claimed");
    require(!ghostVuEpochFulfilled[2] && ghostVuEpochExitFeeBps16[2] == 25 && ghostVuEpochSharesRequested256[2] == 0
        && ghostVuEpochPE256[2] == 0 && ghostVuEpochObligation256[2] == 0 && ghostVuEpochPaid256[2] == 0
        && ghostVuEpochClaimedShares256[2] == 0 && ghostVuEpochDelivered256[2] == 0,
        "SCOPE: epoch two open and empty");
}

// One holder's single request, which it has not claimed from yet.
function vuWaitRequest(address holder, mathint shares) {
    require(ghostVuRequested256[1][holder] == shares && ghostVuEpochQueued[1][holder]
        && ghostVuClaimed256[1][holder] == 0
        && ghostVuControllerEpochsLength[holder] == 1 && ghostVuControllerEpochsElements[holder][0] == 1
        && ghostVuClaimHead256[holder] == 0,
        "SCOPE: the holder queued all its shares in epoch one and has claimed nothing yet");
    require(ghostERC20Balances128[_VifiUSDC][holder] == 0, "SCOPE: the holder has no share left outside the queue");
    require(holder != 0 && holder != _VifiUSDC && holder != _VifiUSDC.metaVifiExt() && holder != _VifiUSDC.asset()
        && holder != ghostMvCvlKeeper && holder != _VifiUSDC.governanceExt(),
        "SCOPE: the holder is an account outside the protocol");
}

// The core with one currency registered, two venues that both answer, a loss at the first of them and no pause.
function vuWaitCore(address claimant) {
    address core = _VifiUSDC.metaVifiExt();
    address usdc = _VifiUSDC.asset();
    require(ghostMvCvlAU256 == VU_WAIT_FLOAT() && ghostMvCvlAResU256 == VU_WAIT_FUNDED()
        && ghostMvCvlTU256 == VU_WAIT_PURSE(),
        "SCOPE: the float, the part of it reserved for the two holders, and the manager's fees");
    require(ghostMvCvlResidual256 == VU_WAIT_LOSS(),
        "UNSAFE: a venue loss of 4,399.999999 USDC that no mark has booked yet");
    require(ghostMvCvlAycFrozenHeld256 == 0 && ghostMvCvlPausedUntil256 == 0,
        "UNSAFE: no venue frozen and no pause while the loss waits");
    require(ghostMvCvlAdapterCount256 == 2 && ghostMvCvlAycTotal256 == VU_WAIT_IN_VENUES(),
        "UNSAFE: two venues, worth 115,559.999999 USDC after the loss");
    require(ghostERC20Balances128[usdc][core] == VU_WAIT_IDLE() && ghostERC20Balances128[usdc][_VifiUSDC] == 0
        && ghostERC20Balances128[usdc][claimant] == 0,
        "SCOPE: the core's idle USDC; the vault and the claimant hold none");
}

// The whole start; the claimant is the caller, who claims for itself.
function setupVuClaimWait(env e, address other) {
    address claimant = e.msg.sender;
    vuWaitVault(e);
    vuWaitEpochs();
    require(claimant != other, "SCOPE: two holders");
    vuWaitRequest(claimant, VU_WAIT_CLAIMANT_SHARES());
    vuWaitRequest(other, VU_WAIT_OTHER_SHARES());
    require(ghostERC20TotalSupply256[_VifiUSDC] == 0 && ghostERC20Balances128[_VifiUSDC][_VifiUSDC] == 0,
        "SCOPE: the pricing burned the queued shares, which were all there were");
    vuWaitCore(claimant);
}

// The venues' answer to the claim, worked by hand from the sUSDS exchange's rounding: the first venue has no cash and
// refuses, and sUSDS, at 1.108156666934249563 USDC a share, pays the missing 4,282.499999 and loses one unit more.
function vuWaitVenueAnswered(mathint floatBefore, mathint assets) {
    require(ghostMvCvlDrawPulls256 == 1
        && ghostERC20Balances128[_VifiUSDC.asset()][_VifiUSDC.metaVifiExt()] == 0,
        "UNSAFE: only sUSDS pays, and exactly what the core lacks");
    require(floatBefore - assets - ghostMvCvlAU256 == 1,
        "UNSAFE: the pull costs sUSDS one unit more than it pays, worked out by hand and not proved");
}
