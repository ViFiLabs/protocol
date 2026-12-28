// A vault one hour after its launch, on the client's settings, before anybody uses it.

import "VifiUSDC_solo.spec";
import "VifiUSDC_new_deployment_definitions.spec";

// The deployment's time and the time the limits are asked.
definition VU_LAUNCH_TIME() returns mathint = 1794787200;
definition VU_LAUNCH_ASKED_AT() returns mathint = 1794790800;

// An address one of the vault's neighbours or a user can have: no precompile and not the vault itself.
definition VU_LAUNCH_PLAIN_ADDRESS(address a) returns bool = to_mathint(a) > 65535 && a != _VifiUSDC;

// The fees and epoch times the deployment sets, and epoch one, which nobody has joined.
function vuLaunchSettings(env e) {
    // (config: config.toml vault_fees.entry_bps, vault_fees.exit_bps, vault_fees.management_bps)
    require(ghostVuEntryFeeBps16 == 25 && ghostVuExitFeeBps16 == 25 && ghostVuMgmtFeeBps16 == 0
        && ghostVuPerfFeeBps16 == 0 && ghostVuFeeDustWad256 == 0, // (config: config.toml vault_fees.performance_bps, -)
        "SCOPE: the entry and exit fees of 0.25% and no time fee, as the deployment's config sets");
    // (config: config.toml vault_epochs.cooldown_seconds, vault_epochs.epoch_length_seconds)
    require(ghostVuCooldown64 == 604800 && ghostVuEpochLength64 == 1209600,
        "SCOPE: the cooldown of 7 days and the epoch of 14, as the deployment's config sets");
    require(e.block.timestamp == VU_LAUNCH_ASKED_AT() && ghostVuLastFeeAccrual64 == VU_LAUNCH_TIME(),
        "SCOPE: the limits are asked one hour after the launch");
    require(ghostVuEpochCutoffTime64[1] == VU_LAUNCH_TIME() + 1209600
        && ghostVuEpochEligibleTime64[1] == VU_LAUNCH_TIME() + 1209600 + 604800
        && ghostVuEpochExitFeeBps16[1] == 25 && !ghostVuEpochFulfilled[1]
        && ghostVuEpochSharesRequested256[1] == 0 && ghostVuUnpricedSharesSum == 0,
        "SCOPE: epoch one opened at the launch and nobody has queued a share");
}

// The user who asks, the core, its USDC, the governance, the keeper and the factory: six ordinary, distinct addresses.
function vuLaunchAddresses(address user) {
    address core = _VifiUSDC.metaVifiExt();
    address usdc = _VifiUSDC.asset();
    address governance = _VifiUSDC.governanceExt();
    require(VU_LAUNCH_PLAIN_ADDRESS(user) && VU_LAUNCH_PLAIN_ADDRESS(core) && VU_LAUNCH_PLAIN_ADDRESS(usdc)
        && VU_LAUNCH_PLAIN_ADDRESS(governance) && VU_LAUNCH_PLAIN_ADDRESS(ghostMvCvlKeeper)
        && VU_LAUNCH_PLAIN_ADDRESS(ghostMvCvlFactory),
        "SCOPE: none of the six is a precompile or the vault");
    require(user != core && user != usdc && user != governance && user != ghostMvCvlKeeper
        && user != ghostMvCvlFactory,
        "SCOPE: the user is an account outside the protocol");
    require(governance != usdc && ghostMvCvlKeeper != usdc && ghostMvCvlFactory != usdc
        && ghostMvCvlFactory != core && ghostMvCvlFactory != governance && ghostMvCvlFactory != ghostMvCvlKeeper,
        "SCOPE: the protocol's contracts and USDC are contracts of their own");
    require(ghostERC20Balances128[usdc][core] == 0 && ghostERC20Balances128[usdc][_VifiUSDC] == 0,
        "SCOPE: neither the core nor the vault holds USDC yet");
}

// The whole start: a new vault over a new core.
function setupVuJustLaunched(env e) {
    requireNewlyDeployedVault();
    requireNewlyDeployedCore();
    require(ghostMvCvlAdapterCount256 == 0, "SCOPE: a new core lists no venue");
    vuLaunchSettings(e);
    vuLaunchAddresses(e.msg.sender);
}
