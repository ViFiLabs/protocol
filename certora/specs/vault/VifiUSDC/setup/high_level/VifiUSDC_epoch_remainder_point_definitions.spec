// A new vault whose two holders deposited 1,000.10 USDC each and queued every share; the first of them has claimed.

import "../core/VifiUSDC_solo.spec";

// The shares each holder got for 1,000.10 USDC less the 0.25% entry fee, 18 decimals.
definition VU_REMAINDER_SHARES() returns mathint = 997599750000000000000;

// What the epoch owes both holders after the 0.25% exit fee, an odd number of raw USDC units.
definition VU_REMAINDER_OBLIGATION() returns mathint = 1990211501;

// What one holder's claim pays: half of the obligation, rounded down.
definition VU_REMAINDER_CLAIM() returns mathint = 995105750;

// The manager's purse after the two entry fees and the exit fee.
definition VU_REMAINDER_PURSE() returns mathint = 9988499;

// The vault on the client's launch settings, one hour after its first epoch was priced and funded in full.
function vuRemainderVault(env e) {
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
    require(ghostERC20TotalSupply256[_VifiUSDC] == 0 && ghostVuHighWaterMark256 == 1000000000000000000,
        "SCOPE: the fulfilment burned every share, all bought at one dollar");
    require(ghostVuPendingFees256 == 0 && ghostVuFeeDustWad256 == 0,
        "SCOPE: every fee booked to the manager's purse at once");
    require(ghostVuOutstandingObligation256 == VU_REMAINDER_OBLIGATION() - VU_REMAINDER_CLAIM(),
        "SCOPE: what the epoch still owes after the first holder's claim");
}

// Epoch one, priced at one dollar a share, and epoch two, which nobody has joined.
function vuRemainderEpochs() {
    require(ghostVuEpochCutoffTime64[1] == 1795996800 && ghostVuEpochEligibleTime64[1] == 1796601600
        && ghostVuEpochCutoffTime64[2] == 1797206400 && ghostVuEpochEligibleTime64[2] == 1797811200,
        "SCOPE: the two epochs' deadlines, fourteen days apart, counted from the deployment");
    require(ghostVuEpochFulfilled[1] && ghostVuEpochExitFeeBps16[1] == 25
        && ghostVuEpochSharesRequested256[1] == 2 * VU_REMAINDER_SHARES()
        && ghostVuEpochPE256[1] == 1000000000000000000,
        "SCOPE: epoch one holds both holders' shares, priced at one dollar");
    require(ghostVuEpochObligation256[1] == VU_REMAINDER_OBLIGATION()
        && ghostVuEpochPaid256[1] == VU_REMAINDER_OBLIGATION(),
        "SCOPE: epoch one's debt after the exit fee, all of it reserved by the core");
    require(ghostVuEpochClaimedShares256[1] == VU_REMAINDER_SHARES()
        && ghostVuEpochDelivered256[1] == VU_REMAINDER_CLAIM(),
        "SCOPE: the first holder's whole claim, paid with the half unit rounded away");
    require(!ghostVuEpochFulfilled[2] && ghostVuEpochExitFeeBps16[2] == 25 && ghostVuEpochSharesRequested256[2] == 0
        && ghostVuEpochPE256[2] == 0 && ghostVuEpochObligation256[2] == 0 && ghostVuEpochPaid256[2] == 0
        && ghostVuEpochClaimedShares256[2] == 0 && ghostVuEpochDelivered256[2] == 0,
        "SCOPE: epoch two open and empty");
}

// Both holders' requests: one entry each in the queue, the first one spent and the second one untouched.
function vuRemainderHolders(address first, address second) {
    require(first != second && first != 0 && second != 0, "SCOPE: two holders, each its own controller");
    require(ghostVuRequested256[1][first] == VU_REMAINDER_SHARES() && ghostVuEpochQueued[1][first]
        && ghostVuClaimed256[1][first] == VU_REMAINDER_SHARES()
        && ghostVuControllerEpochsLength[first] == 1 && ghostVuControllerEpochsElements[first][0] == 1
        && ghostVuClaimHead256[first] == 0,
        "SCOPE: the first holder claimed its whole request");
    require(ghostVuRequested256[1][second] == VU_REMAINDER_SHARES() && ghostVuEpochQueued[1][second]
        && ghostVuClaimed256[1][second] == 0
        && ghostVuControllerEpochsLength[second] == 1 && ghostVuControllerEpochsElements[second][0] == 1
        && ghostVuClaimHead256[second] == 0,
        "SCOPE: the second holder has claimed nothing yet");
}

// The core with the vault's float only: no currency registered, no venue listed, no loss and no pause.
function vuRemainderCore(address second) {
    address core = _VifiUSDC.metaVifiExt();
    address usdc = _VifiUSDC.asset();
    require(ghostMvCvlAU256 == VU_REMAINDER_OBLIGATION() - VU_REMAINDER_CLAIM()
        && ghostMvCvlAResU256 == VU_REMAINDER_OBLIGATION() - VU_REMAINDER_CLAIM()
        && ghostMvCvlTU256 == VU_REMAINDER_PURSE(),
        "SCOPE: the float, all of it reserved for the second holder, and the manager's fees");
    require(ghostMvCvlNavRest256 == 0 && ghostMvCvlResidual256 == 0 && ghostMvCvlAdapterCount256 == 0
        && ghostMvCvlAycTotal256 == 0 && ghostMvCvlAycFrozenHeld256 == 0 && ghostMvCvlPausedUntil256 == 0,
        "UNSAFE: no currency, venue, loss or pause yet");
    require(ghostERC20Balances128[usdc][core] == VU_REMAINDER_OBLIGATION() - VU_REMAINDER_CLAIM() + VU_REMAINDER_PURSE()
        && ghostERC20Balances128[usdc][_VifiUSDC] == 0 && ghostERC20Balances128[usdc][second] == 0,
        "SCOPE: the core holds the float and the purse in USDC; the vault and the second holder hold none");
}

// The whole start; the second holder is the caller, who claims for itself.
function setupVuEpochRemainder(env e, address first) {
    address second = e.msg.sender;
    vuRemainderVault(e);
    vuRemainderEpochs();
    vuRemainderHolders(first, second);
    vuRemainderCore(second);
    require(second != _VifiUSDC.metaVifiExt() && second != _VifiUSDC.asset() && second != ghostMvCvlKeeper
        && second != _VifiUSDC.governanceExt(),
        "SCOPE: the second holder is an account outside the protocol");
    require(first != _VifiUSDC && first != _VifiUSDC.metaVifiExt() && first != _VifiUSDC.asset()
        && first != ghostMvCvlKeeper && first != _VifiUSDC.governanceExt(),
        "SCOPE: the first holder is an account outside the protocol too");
}
