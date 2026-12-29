// A start a real vault and core can hold: the launch fees set at deployment, then a first deposit of one dollar.

import "VifiUSDC_LinkedMetaVifi_properties_mint_point_definitions.spec";

// The shares one dollar buys once the entry fee of 2,500 raw units is taken: 0.9975 of a share.
definition UM_LAUNCH_SHARES() returns mathint = 997500 * 10^12;

// The settings as the deployment applies them, but for the management fee, which each run file sets.
function umPinTheLaunchSettings() {
    // (config: config.toml vault_epochs.cooldown_seconds, vault_epochs.epoch_length_seconds)
    require(ghostVuCooldown64 == 604800 && ghostVuEpochLength64 == 1209600,
        "SCOPE: a cooldown of 7 days and epochs of 14, as the deployment's config sets");
    // (config: config.toml vault_fees.entry_bps, vault_fees.exit_bps, vault_fees.performance_bps)
    require(ghostVuEntryFeeBps16 == 25 && ghostVuExitFeeBps16 == 25 && ghostVuPerfFeeBps16 == 0,
        "SCOPE: entry and exit fees of 25 bps and no performance fee, as the deployment's config sets");
    // (config: config.toml ayc.ramp.initial_bps, ayc.ramp.step_bps, ayc.ramp.ceiling_bps, ayc.ramp.window)
    require(ghostMvAycRampInitialBps256 == 500 && ghostMvAycRampStepBps256 == 500
        && ghostMvAycRampCeilingBps256 == 4000 && ghostMvAycRampWindow256 == 604800,
        "SCOPE: the limits on a venue's cap at the deployment's config");
    require(ghostMvPausedUntil256 == 0, "SCOPE: no pause ever set");
    require(ghostMvCurrencyIdsLength == 0 && !ghostMvCurrencyTerminated[to_bytes32(0)],
        "SCOPE: no currency registered, so the empty id is not closed");
    require(ghostMvAycVenuesLength == 0 && !ghostMvAycExemptionSpent && _MetaVifi.ayc.roundingLiability == 0
        && _MetaVifi.ayc.roundingReserve == 0 && _MetaVifi.ayc.pendingGain == 0, "SCOPE: no venue ever listed");
}

// Epoch 1 open or due, before any pricing: the vault deployed at Unix 1793059190, the deposit's entry fee already in
// the manager's purse, the rest the core's float.
function umPinTheFirstDollarAtLaunchFees(env e) {
    uint64 epoch = 1;
    uint64 next = 2;
    address usdc = _MetaVifi.usdc();
    umPinTheLaunchSettings();
    require(ghostVuEpochIndex64 == 1 && ghostVuSettlementEpoch64 == 1
        && (forall uint64 ep. !ghostVuEpochFulfilled[ep]), "SCOPE: epoch 1 alone was opened, and no epoch is priced");
    require(ghostVuEpochCutoffTime64[epoch] == 1794268790 && ghostVuEpochEligibleTime64[epoch] == 1794873590
        && ghostVuEpochCutoffTime64[next] == 0 && ghostVuEpochEligibleTime64[next] == 0,
        "SCOPE: epoch 1 closes 14 days after the deployment and waits 7 more; epoch 2 is not opened yet");
    require(ghostVuEpochExitFeeBps16[epoch] == 25 && ghostVuEpochExitFeeBps16[next] == 0,
        "SCOPE: epoch 1 carries the exit fee of 25 bps, as the fee setting writes it");
    require(ghostVuEpochObligation256[epoch] == 0 && ghostVuEpochObligation256[next] == 0
        && ghostVuEpochPaid256[epoch] == 0 && ghostVuEpochPaid256[next] == 0 && ghostVuEpochPE256[epoch] == 0
        && ghostVuOutstandingObligation256 == 0, "SCOPE: nothing owed or paid yet");
    require(ghostVuEpochSharesRequested256[next] == 0 && ghostVuEpochClaimedShares256[epoch] == 0
        && ghostVuEpochDelivered256[epoch] == 0, "SCOPE: nothing asked back in epoch 2, nothing claimed");
    require(ghostVuPendingFees256 == 0 && ghostVuFeeDustWad256 == 0,
        "SCOPE: no fee queued, the deposit's own was booked at once");
    require(ghostERC20TotalSupply256[_VifiUSDC] == UM_LAUNCH_SHARES(),
        "SCOPE: the shares the first deposit bought, at one dollar a share");
    require(ghostVuHighWaterMark256 == 10^18, "SCOPE: the high-water mark at one dollar, as the first deposit sets it");
    require(ghostMvAU256 == 997500 && ghostMvAResU256 == 0 && ghostMvTU256 == 2500,
        "SCOPE: the float is the deposit less its entry fee, none of it reserved, and the fee is in the purse");
    require(ghostERC20Balances128[usdc][_MetaVifi] == 1000000 && ghostERC20Balances128[usdc][_VifiUSDC] == 0,
        "SCOPE: the core holds the dollar idle, the vault none");
    // The token model has five holders, their balances adding up to its supply.
    require(ghostErc20AccountsValues[usdc][0] == _MetaVifi && ghostErc20AccountsValues[usdc][1] == _VifiUSDC
        && ghostERC20Balances128[usdc][ghostErc20AccountsValues[usdc][2]] == 0
        && ghostERC20Balances128[usdc][ghostErc20AccountsValues[usdc][3]] == 0
        && ghostERC20Balances128[usdc][ghostErc20AccountsValues[usdc][4]] == 0,
        "SCOPE: no other holder has any USDC, the depositor put in its only dollar");
    require(!ghostVifiKeeperMarkRefuses[ghostVifiKeeperMarkCalls], "SCOPE: the keeper's mark goes through");
    umPinTheMintPointAddresses(e, e.msg.sender);
}
