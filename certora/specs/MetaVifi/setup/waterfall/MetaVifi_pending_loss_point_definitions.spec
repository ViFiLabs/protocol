// A vault whose venue loss was marked a day ago and still stands past the vault's claim, its redeemers waiting.

import "../../MetaVifi_state/MetaVifi_valid_state.spec";
import "../core/MetaVifi_solo.spec";
import "../core/MetaVifi_baseline_cuts.spec";
import "../core/MetaVifi_real_registration_definitions.spec";
import "../currency/MetaVifi_currency_single_cut_books.spec";
import "MetaVifi_waterfall_slice_read_word.spec";

// The USDC set aside for redeemers whose epoch was fulfilled, 199,500 USDC; the mark took all the float above it.
definition MV_PENDING_RESERVED() returns mathint = 199500000000;

// The loss the mark could not place, 1,137.370557 USDC.
definition MV_PENDING_LOSS() returns mathint = 1137370557;

// NGN two days after its registration and still live. Its settings come from mvPendingLossRegistration.
function mvPendingLossOneCurrency() {
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated,
        "UNSAFE: one currency registered, and live");
}

// The currency's books after the mark took its fee book and headroom and the raise took what the pool could give.
function mvPendingLossCurrencyBooks() {
    require(ghostERC20TotalSupply256[ghostMvOneCurrencyFt] == 16263465468924000000001329
        && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == 12237370556000000000001,
        "SCOPE: the supplies left after the raise burned what it pulled, a supply ratio of 1329");
    require(ghostMvOneCurrencySU256 == 12237370557 && ghostMvOneCurrencyHU256 == 0 && ghostMvOneCurrencyQU256 == 0
        && ghostMvOneCurrencyBU256 == 0 && ghostMvOneCurrencySLossU256 == 0 && ghostMvOneCurrencyBLossU256 == 0,
        "SCOPE: the escrow left, one raw unit above the supply; hub and fee books empty, no claim cut");
    require(ghostMvOneCurrencyXR256 == 12237370556000000000001 && ghostMvOneCurrencyZR256 == 0
        && ghostMvOneCurrencyZF256 == 1010101958480157,
        "SCOPE: every redemption token pooled, and the parked fiat the raise could not use");
}

// The vault's books: the float is the reservation alone, and the record of the pending loss is one day old.
function mvPendingLossVaultBooks(env e) {
    require(ghostMvAU256 == MV_PENDING_RESERVED() && ghostMvAResU256 == MV_PENDING_RESERVED()
        && ghostMvTU256 == 1500000000,
        "SCOPE: the float down to the reservation, and the manager's fees, which a mark leaves");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 6100000000,
        "SCOPE: the core's idle USDC, which neither the mark nor the raise moves");
    require(ghostMvAdapter == 0, "SCOPE: no deprecated adapter");
    // (config: config.toml -, governance.windows.pending_loss_window, -)
    require(_MetaVifi.pendingLossSinceView(e) == 1794960000 && _MetaVifi.pendingLossWindow(e) == 604800
        && e.block.timestamp == 1795046400,
        "SCOPE: the record opened by the mark one day before, inside the window of seven days");
}

// The first venue on the client's settings: 405,000 USDC deposited, 206,000 left after the loss.
function mvPendingLossVenue(env e) {
    require(ghostMvAycVenuesLength == 1 && ghostMvAycVenuesElements[0] == ghostMvVenueOne
        && ghostMvAycListed[ghostMvVenueOne] && !ghostMvAycClosed[ghostMvVenueOne] && ghostMvAycExemptionSpent,
        "UNSAFE: one venue listed, the first, so its cap skips the ramp");
    // (config: config.toml ayc.exposure_cap, ayc.max_gain_bps, ayc.max_age, ayc.freeze_window)
    require(ghostMvAycParamsExposureCap256[ghostMvVenueOne] == 500000000000
        && ghostMvAycParamsMaxGainBps256[ghostMvVenueOne] == 2000
        && ghostMvAycParamsMaxAge256[ghostMvVenueOne] == 2592000
        && ghostMvAycParamsFreezeWindow256[ghostMvVenueOne] == 604800,
        "SCOPE: the venue's listing values as the deployment's config sets them");
    require(ghostMvAycSilentSince256[ghostMvVenueOne] == 0
        && ghostMvAycCapRaisedAt256[ghostMvVenueOne] == 1794877200
        && ghostMvAycMarked256[ghostMvVenueOne] == 207137370557,
        "SCOPE: the venue's watermark lowered by what the mark and the raise booked");
    require(ghostWfVenueAnswers[ghostMvVenueOne][to_bytes4(0xd3f6ed0f)]
        && ghostWfVenueAnswers[ghostMvVenueOne][to_bytes4(0xb11c4eec)]
        && ghostWfVenueValue[ghostMvVenueOne] == 206000000000
        && to_mathint(ghostWfVenuePriceTime[ghostMvVenueOne]) == to_mathint(e.block.timestamp),
        "SCOPE: the venue answers 206,000 USDC, at a price of this block");
}

// The venue's gas limits and its address, and the second venue, never listed.
function mvPendingLossVenueListing() {
    address v = ghostMvVenueOne;
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas)
    require(currentContract.ayc.params[v].readGas == 280000, "SCOPE: the first venue's read cap in the config");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas)
    require(currentContract.ayc.params[v].writeGas == 690000, "SCOPE: the first venue's withdrawal cap in the config");
    require(v != _MetaVifi.usdc() && v != _MetaVifi.poolManager() && v != ghostMvOneCurrencyVpammKeyHooks
        && v != ghostMvOneCurrencyVarqKeyHooks, "SCOPE: the venue is a contract of its own");
    require(!ghostMvAycListed[ghostMvVenueTwo] && ghostMvAycMarked256[ghostMvVenueTwo] == 0,
        "SCOPE: the second venue was never listed and has no watermark");
}

// The pools after one purchase of 1,100 USDC, the mark's take of the headroom and the raise's pull of the liquidity.
function mvPendingLossPools() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    mvRealVpammAt(631967695090951409871230669035, 41532, 97612043733272539086471);
    mvRealVpammLedger(12237370556000000000001, 778607711369389275977440);
    require(ghostERC20Balances128[ft][pm] == 778607711369389275977440
        && ghostERC20Balances128[rt][pm] == 12237370556000000000001
        && ghostERC20Balances128[ft][_MetaVifi] == 1010101958480157 && ghostERC20Balances128[rt][_MetaVifi] == 0,
        "SCOPE: the PoolManager holds the pool's two legs, the core the parked fiat alone");
    mvRealStablePoolSeed();
}

// What the registration and the deployment set, which neither the loss, the mark nor the raise changed.
function mvPendingLossRegistration(env e) {
    mvRealPoolKeys();
    mvRealStablePoolSettings();
    mvRealStablePoolClaims();
    mvRealRecordedDepth(e);
    mvRealGenesisRate(e);
    mvRealCurrencySettings();
    mvRealNoRent();
    mvRealClocksNeverStarted(e);
    mvRealNothingOpenWithV4();
    mvRealContractsApart();
    mvRealRoles();
    mvRealDeploymentLimits(e);
    // (config: config.toml fees.max_gamma)
    require(ghostViFiFactoryMaxGamma == 50000000000000000,
        "SCOPE: the factory's ceiling on a currency's fee at the deployment's config");
    require(ghostMvOneCosignedAtOf256 == 0, "SCOPE: nobody has co-signed a close of the currency");
}

// The whole start: any caller, the day after the mark.
function setupMvPendingLoss(env e) {
    SETUP_MV(e, e);
    mvPendingLossOneCurrency();
    mvPendingLossCurrencyBooks();
    mvPendingLossVaultBooks(e);
    mvPendingLossVenue(e);
    mvPendingLossVenueListing();
    mvPendingLossPools();
    mvPendingLossRegistration(e);
}
