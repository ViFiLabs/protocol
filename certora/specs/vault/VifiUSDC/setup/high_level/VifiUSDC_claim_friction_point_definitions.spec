// A vault that owes its larger holder a redemption, with 9,960 of its 200,000 USDC in its second venue, sUSDS.

import "../core/VifiUSDC_solo.spec";

// The shares bought with 195,000 and 5,000 USDC less the 0.25% entry fee, 18 decimals.
definition VU_FRICTION_LEAVER_SHARES() returns mathint = 194512500000000000000000;
definition VU_FRICTION_STAYER_SHARES() returns mathint = 4987500000000000000000;

// What the epoch owes the holder who leaves, after the 0.25% exit fee, raw USDC.
definition VU_FRICTION_OBLIGATION() returns mathint = 194026218750;

// The float: the debt above and 4,987.5 USDC behind the holder who stays, less one unit the venue's deposit cost.
definition VU_FRICTION_FLOAT() returns mathint = 199013718749;

// The manager's purse: the two entry fees and the exit fee.
definition VU_FRICTION_PURSE() returns mathint = 986281250;

// The venue's position of 9,960 USDC, worth one unit less, and the USDC the core keeps idle.
definition VU_FRICTION_IN_VENUE() returns mathint = 9959999999;
definition VU_FRICTION_IDLE() returns mathint = 190040000000;

// The vault on the client's launch settings, one hour after its first epoch was priced and funded in full.
function vuFrictionVault(env e) {
    // (config: config.toml vault_fees.entry_bps, vault_fees.exit_bps, vault_fees.management_bps)
    require(ghostVuEntryFeeBps16 == 25 && ghostVuExitFeeBps16 == 25 && ghostVuMgmtFeeBps16 == 0
        && ghostVuPerfFeeBps16 == 0, // (config: config.toml vault_fees.performance_bps)
        "SCOPE: the entry and exit fees of 0.25% and no time fee, as the deployment's config sets");
    // (config: config.toml vault_epochs.cooldown_seconds, vault_epochs.epoch_length_seconds)
    require(ghostVuCooldown64 == 604800 && ghostVuEpochLength64 == 1209600,
        "SCOPE: the cooldown of 7 days and the epoch of 14, as the deployment's config sets");
    require(e.block.timestamp == 1796605200 && ghostVuLastFeeAccrual64 == 1796601600,
        "SCOPE: one hour after the fulfilment, which ran as soon as the cooldown ended");
    require(ghostVuEpochIndex64 == 2 && ghostVuSettlementEpoch64 == 2,
        "SCOPE: the fulfilment opened epoch two and funded epoch one in full");
    require(ghostVuHighWaterMark256 == 1000000000000000000 && ghostVuPendingFees256 == 0
        && ghostVuFeeDustWad256 == 0,
        "SCOPE: every share bought at one dollar, every fee booked to the manager's purse at once");
    require(ghostVuOutstandingObligation256 == VU_FRICTION_OBLIGATION(),
        "SCOPE: the epoch's whole debt is still owed");
}

// Epoch one, priced at one dollar a share and not claimed yet, and epoch two, which nobody has joined.
function vuFrictionEpochs() {
    require(ghostVuEpochCutoffTime64[1] == 1795996800 && ghostVuEpochEligibleTime64[1] == 1796601600
        && ghostVuEpochCutoffTime64[2] == 1797206400 && ghostVuEpochEligibleTime64[2] == 1797811200,
        "SCOPE: the two epochs' deadlines, fourteen days apart, counted from the deployment");
    require(ghostVuEpochFulfilled[1] && ghostVuEpochExitFeeBps16[1] == 25
        && ghostVuEpochSharesRequested256[1] == VU_FRICTION_LEAVER_SHARES()
        && ghostVuEpochPE256[1] == 1000000000000000000,
        "SCOPE: epoch one holds the leaving holder's shares, priced at one dollar");
    require(ghostVuEpochObligation256[1] == VU_FRICTION_OBLIGATION()
        && ghostVuEpochPaid256[1] == VU_FRICTION_OBLIGATION()
        && ghostVuEpochClaimedShares256[1] == 0 && ghostVuEpochDelivered256[1] == 0,
        "SCOPE: epoch one's debt after the exit fee, all of it reserved by the core and none of it claimed");
    require(!ghostVuEpochFulfilled[2] && ghostVuEpochExitFeeBps16[2] == 25 && ghostVuEpochSharesRequested256[2] == 0
        && ghostVuEpochPE256[2] == 0 && ghostVuEpochObligation256[2] == 0 && ghostVuEpochPaid256[2] == 0
        && ghostVuEpochClaimedShares256[2] == 0 && ghostVuEpochDelivered256[2] == 0,
        "SCOPE: epoch two open and empty");
}

// The holder who leaves has one untouched request; the holder who stays owns every share left.
function vuFrictionHolders(address leaver, address stayer) {
    require(leaver != stayer && leaver != 0 && stayer != 0 && stayer != _VifiUSDC,
        "SCOPE: two holders, neither of them the vault");
    require(ghostVuRequested256[1][leaver] == VU_FRICTION_LEAVER_SHARES() && ghostVuEpochQueued[1][leaver]
        && ghostVuClaimed256[1][leaver] == 0
        && ghostVuControllerEpochsLength[leaver] == 1 && ghostVuControllerEpochsElements[leaver][0] == 1
        && ghostVuClaimHead256[leaver] == 0,
        "SCOPE: the leaving holder queued all its shares and has claimed nothing yet");
    require(ghostERC20TotalSupply256[_VifiUSDC] == VU_FRICTION_STAYER_SHARES()
        && ghostERC20Balances128[_VifiUSDC][stayer] == VU_FRICTION_STAYER_SHARES()
        && ghostERC20Balances128[_VifiUSDC][leaver] == 0 && ghostERC20Balances128[_VifiUSDC][_VifiUSDC] == 0,
        "SCOPE: the fulfilment burned the queued shares, so the staying holder owns the rest");
}

// The core with the vault's float only: no currency, no loss, no pause, and two venues of which one holds USDC.
function vuFrictionCore(address leaver) {
    address core = _VifiUSDC.metaVifiExt();
    address usdc = _VifiUSDC.asset();
    require(ghostMvCvlAU256 == VU_FRICTION_FLOAT() && ghostMvCvlAResU256 == VU_FRICTION_OBLIGATION()
        && ghostMvCvlTU256 == VU_FRICTION_PURSE(),
        "SCOPE: the float, the part of it reserved for the leaving holder, and the manager's fees");
    require(ghostMvCvlNavRest256 == 0 && ghostMvCvlResidual256 == 0 && ghostMvCvlAycFrozenHeld256 == 0
        && ghostMvCvlPausedUntil256 == 0,
        "UNSAFE: no currency, loss, frozen venue or pause yet");
    require(ghostMvCvlAdapterCount256 == 2 && ghostMvCvlAycTotal256 == VU_FRICTION_IN_VENUE(),
        "UNSAFE: two venues, the first one empty");
    require(ghostERC20Balances128[usdc][core] == VU_FRICTION_IDLE() && ghostERC20Balances128[usdc][_VifiUSDC] == 0
        && ghostERC20Balances128[usdc][leaver] == 0,
        "SCOPE: the core's idle USDC; the vault and the leaving holder hold none");
}

// The whole start; the leaving holder is the caller, who claims for itself.
function setupVuClaimFriction(env e, address stayer) {
    address leaver = e.msg.sender;
    vuFrictionVault(e);
    vuFrictionEpochs();
    vuFrictionHolders(leaver, stayer);
    vuFrictionCore(leaver);
    require(leaver != _VifiUSDC.metaVifiExt() && leaver != _VifiUSDC.asset() && leaver != ghostMvCvlKeeper
        && leaver != _VifiUSDC.governanceExt(),
        "SCOPE: the leaving holder is an account outside the protocol");
    require(stayer != _VifiUSDC.metaVifiExt() && stayer != _VifiUSDC.asset() && stayer != ghostMvCvlKeeper
        && stayer != _VifiUSDC.governanceExt(),
        "SCOPE: the staying holder is an account outside the protocol too");
}

// The venues' answer to the claim, worked by hand from the sUSDS exchange's rounding: the empty venue is passed over,
// and sUSDS, at 1.108156666934249563 USDC a share, pays the missing 3,986.218750 and its value falls by one unit more.
function vuFrictionVenueAnswered(mathint floatBefore, mathint assets) {
    require(ghostMvCvlDrawPulls256 == 1
        && ghostERC20Balances128[_VifiUSDC.asset()][_VifiUSDC.metaVifiExt()] == 0,
        "UNSAFE: one venue pays, and exactly what the core lacks");
    require(floatBefore - assets - ghostMvCvlAU256 == 1,
        "UNSAFE: the exchange rounds against the venue, whose value falls by one unit more than it pays");
}
