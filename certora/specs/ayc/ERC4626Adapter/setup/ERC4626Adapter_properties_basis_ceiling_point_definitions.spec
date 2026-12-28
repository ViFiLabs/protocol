// One ERC-4626 venue above its gain ceiling, and the core's pull of the whole value it counts.

import "../ERC4626Adapter_valid_state.spec";
import "ERC4626Adapter_solo_accounting.spec";
import "ERC4626Adapter_properties_basis_definitions.spec";

// The value the venue counts, 120,000 USDC in 6 decimals: the basis and a fifth of it.
definition AY_CEILING_POINT_PULL() returns uint256 = 120000000000;

// The value the pull leaves in the venue, 4,999.999999 USDC.
definition AY_CEILING_POINT_LEFT() returns mathint = 4999999999;

// The core's float, fees and cash once LPs put in 2,100,000 USDC, two venues got 100,000 each and a claim is due.
function ayCeilingPointCoreLedger(address core) {
    require(ghostMvCvlUsdc == _ERC4626Adapter.usdc(), "SCOPE: the core holds the adapter's USDC");
    require(ghostMvCvlAU256 == 2089612155385 && ghostMvCvlTU256 == 10387844612,
        "SCOPE: the core's float and manager fees after the entry and exit fees and the deposits' rounding");
    require(ghostMvCvlAResU256 == 2050000000000, "SCOPE: 2,050,000 USDC reserved for the claim being paid");
    require(ghostERC20Balances128[_ERC4626Adapter.usdc()][core] == 1900000000000,
        "SCOPE: the core's idle USDC, 150,000 short of the claim");
    require(ghostMvCvlResidual256 == 0 && ghostMvCvlNavRest256 == 0 && ghostMvCvlPausedUntil256 == 0,
        "SCOPE: no loss to book, no currency registered and no pause");
}

// The core's row for this venue, listed first on the client's settings, and its totals over both venues.
function ayCeilingPointCoreVenueRow() {
    // (config: config.toml ayc.exposure_cap, ayc.max_age, ayc.freeze_window)
    require(ghostMvCvlExposureCap256[_ERC4626Adapter] == 500000000000
        && ghostMvCvlMaxAge256[_ERC4626Adapter] == 2592000 && ghostMvCvlFreezeWindow256[_ERC4626Adapter] == 604800,
        "SCOPE: the venue's cap, price age and freeze window, as the config sets");
    require(ghostMvCvlAycMarked256[_ERC4626Adapter] == 99999999999,
        "SCOPE: the core's record of the 100,000 USDC deposit, a unit less by the vault's rounding");
    require(ghostMvCvlAdapterCount256 == 2 && ghostMvCvlAycTotal256 == 219999999999
        && ghostMvCvlAycFrozenHeld256 == 0,
        "SCOPE: two venues, worth 120,000 and 99,999.999999 USDC as the core counts them, neither silent");
}

// The core, its keeper and factory, the USDC and the vault: no precompile, and each a contract of its own.
function ayCeilingPointAddresses(address core, address vault) {
    address usdc = _ERC4626Adapter.usdc();
    address keeper = ghostMvCvlKeeper;
    address factory = ghostMvCvlFactory;
    require(to_mathint(core) > 65535 && to_mathint(vault) > 65535 && to_mathint(usdc) > 65535
        && to_mathint(keeper) > 65535 && to_mathint(factory) > 65535,
        "SCOPE: no neighbour of the adapter sits at a precompile's address");
    require(keeper != core && keeper != vault && keeper != usdc && keeper != _ERC4626Adapter && keeper != factory
        && factory != core && factory != vault && factory != usdc && factory != _ERC4626Adapter,
        "SCOPE: the core's keeper and factory are contracts of their own");
}

// The venue after one deposit of 100,000 USDC and a gift of shares worth 25,000 USDC, the core its caller.
function setupERC4626CeilingPoint(env e, address to) {
    setupBaseAYCAdapterValidState(e);
    address core = _ERC4626Adapter.metaVifi();
    address vault = _ERC4626Adapter.vault();
    // (config: config.toml ayc.max_gain_bps)
    require(ghostMvCvlMaxGainBps256[_ERC4626Adapter] == 2000, "SCOPE: the gain ceiling of 20%, as the config sets");
    require(ghostAyPrincipal256 == 100000000000, "SCOPE: the basis one deposit of 100,000 USDC leaves");
    require(ghostAccVenueAssets[vault] == 412100000000000
        && ghostERC20TotalSupply256[vault] == 400097087378640776699029126,
        "UNSAFE: one vault of 412.1 million USDC at 1.03 USDC a share, figures of our own");
    require(ghostERC20Balances128[vault][_ERC4626Adapter] == 121359223300970873786407,
        "SCOPE: the shares of the deposit and of the gift, worth 124,999.999999 USDC");
    require(e.msg.sender == core && to == core, "SCOPE: the core pulls to itself, as its funding does");
    require(e.block.timestamp == 1788296549, "SCOPE: a block time in September 2026");
    ayCeilingPointCoreLedger(core);
    ayCeilingPointCoreVenueRow();
    ayCeilingPointAddresses(core, vault);
}
