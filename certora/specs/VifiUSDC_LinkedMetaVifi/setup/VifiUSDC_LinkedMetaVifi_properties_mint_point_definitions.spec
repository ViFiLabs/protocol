// The vault and the core as a real deployment stands after its first deposit of one dollar, for the mint's reach alone.

import "../../MetaVifi/setup/currency/MetaVifi_currency_deployment_bounds_multi.spec";

// An address a deployed contract or a user can have, and none of the scene's contracts.
function umMintPointIsItsOwnAddress(address a) returns bool {
    return to_mathint(a) > 65535 && !DB_CORE_LIBRARY(a) && a != _MetaVifi && a != _VifiUSDC && a != _AycVenueA
        && a != _AycVenueB && a != _MetaVifi.usdc() && a != _MetaVifi.poolManager();
}

// The parties and the outside contracts, each an address of its own; the minter may mint to itself.
function umPinTheMintPointAddresses(env e, address receiver) {
    address usdc = _MetaVifi.usdc();
    address pm = _MetaVifi.poolManager();
    address keeper = ghostMvKeeper;
    address factory = ghostMvFactory;
    require(to_mathint(_DbAirlockLib) > 65535 && to_mathint(_DbAycLib) > 65535
        && to_mathint(_DbGuarantorLib) > 65535 && to_mathint(_DbMintLib) > 65535
        && to_mathint(_DbOtcLib) > 65535 && to_mathint(_DbTerminationLib) > 65535
        && to_mathint(_DbVARQLib) > 65535 && to_mathint(_DbWaterfallLib) > 65535,
        "SCOPE: the core's eight libraries above the precompiles' addresses");
    require(to_mathint(_MetaVifi) > 65535 && to_mathint(_VifiUSDC) > 65535
        && to_mathint(_AycVenueA) > 65535 && to_mathint(_AycVenueB) > 65535,
        "SCOPE: the core, the vault and both venues above the precompiles' addresses");
    require(to_mathint(usdc) > 65535 && !DB_CORE_LIBRARY(usdc) && to_mathint(pm) > 65535 && !DB_CORE_LIBRARY(pm),
        "SCOPE: the USDC and the PoolManager are neither a precompile nor one of the core's libraries");
    require(usdc != _VifiUSDC && usdc != _AycVenueA && usdc != _AycVenueB,
        "SCOPE: the USDC is neither the vault nor a venue");
    require(umMintPointIsItsOwnAddress(keeper) && umMintPointIsItsOwnAddress(factory) && keeper != factory,
        "SCOPE: the keeper and the factory are two addresses of their own");
    require(umMintPointIsItsOwnAddress(e.msg.sender) && umMintPointIsItsOwnAddress(receiver)
        && e.msg.sender != keeper && e.msg.sender != factory && receiver != keeper && receiver != factory,
        "SCOPE: the minter and the receiver are outsiders, apart from the keeper and the factory");
}

// What the deposit point leaves free, as the constructors and one deposit of one dollar at no fee write it: the vault
// deployed at Unix 1793059190 with the config's epochs, the fee clock stamped at that deposit, its one share at a dollar.
function umPinTheVaultAfterItsFirstDeposit(env e, address receiver) {
    uint64 epoch = 1;
    // (config: config.toml vault_epochs.cooldown_seconds, vault_epochs.epoch_length_seconds)
    require(ghostVuCooldown64 == 604800 && ghostVuEpochLength64 == 1209600
        && ghostVuEpochCutoffTime64[epoch] == 1794268790 && ghostVuEpochEligibleTime64[epoch] == 1794873590,
        "SCOPE: epoch 1 closes 14 days after the deployment and waits 7 more, as the deployment's config sets");
    require(ghostVuLastFeeAccrual64 >= 1793059190 && ghostVuLastFeeAccrual64 <= e.block.timestamp,
        "SCOPE: the last fee accrual at the first deposit, between the deployment and the mint");
    require(ghostVuHighWaterMark256 == 10^18, "SCOPE: the high-water mark at one dollar, as the first deposit sets it");
    require(ghostVuExitFeeBps16 == 0 && ghostVuEpochExitFeeBps16[epoch] == 0 && ghostVuFeeDustWad256 == 0,
        "SCOPE: no fee set yet, as the constructor leaves them");
    require(ghostERC20Balances128[_VifiUSDC][_VifiUSDC] == 0, "SCOPE: no share handed in to the vault");
    // (config: config.toml ayc.ramp.initial_bps, ayc.ramp.step_bps, ayc.ramp.ceiling_bps, ayc.ramp.window)
    require(ghostMvAycRampInitialBps256 == 500 && ghostMvAycRampStepBps256 == 500
        && ghostMvAycRampCeilingBps256 == 4000 && ghostMvAycRampWindow256 == 604800,
        "SCOPE: the limits on a venue's cap at the deployment's config");
    require(!ghostMvCurrencyTerminated[to_bytes32(0)], "SCOPE: no currency registered, so the empty id is not closed");
    umPinTheMintPointAddresses(e, receiver);
}
