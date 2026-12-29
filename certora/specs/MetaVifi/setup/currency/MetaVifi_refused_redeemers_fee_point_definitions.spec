// MV-RC-74d's vault, whose one venue lost half its deposit, for a manager-fee call. Own file: this scene runs the
// library's own loss sum, so the start is written over the registration helpers and the venue read's ghosts alone.

import "../core/MetaVifi_real_unread_limits_definitions.spec";
import "../waterfall/MetaVifi_waterfall_slice_read_word.spec";

// The USDC set aside for redeemers whose epoch was fulfilled, 199,500 USDC.
definition MV_REFUSED_FEE_RESERVED() returns mathint = 199500000000;

// The venue's deposit, 405,000 USDC, and its value after it lost half of it.
definition MV_REFUSED_FEE_DEPOSIT() returns mathint = 405000000000;
definition MV_REFUSED_FEE_VENUE_VALUE() returns mathint = 202500000000;

// NGN one day after its registration, its rate still the genesis one, and one purchase of 1,100 USDC at that rate.
function mvRefusedFeeCurrency(env e) {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated,
        "SCOPE: the start has one registered currency, not closed");
    require(e.block.timestamp == 1794960000
        && ghostOgCvlAcceptedAt64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 1794873600,
        "SCOPE: the call one day after the registration, whose rate still holds");
    require(ghostERC20TotalSupply256[ft] == 67908976200000000000000000
        && ghostERC20TotalSupply256[rt] == 51097800000000000000000,
        "SCOPE: the supplies the genesis set and the purchase mint, a supply ratio of 1329");
    require(ghostMvOneCurrencySU256 == 101097800000 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyQU256 == 2200000 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: the escrow and the fee of 2.2 USDC the purchase leaves, the hub moved into escrow before it");
    require(ghostMvOneCurrencyXR256 == 51097799999999999978180
        && ghostMvOneCurrencyZF256 == 49173000000000000000000004 && ghostMvOneCurrencyZR256 == 21820,
        "SCOPE: the pooled redemption tokens and the parked books, which the purchase leaves as registered");
    require(ghostERC20Balances128[ft][_MetaVifi] == 49173000000000000000000004
        && ghostERC20Balances128[rt][_MetaVifi] == 21820,
        "SCOPE: the core holds the parked fiat and the parked redemption tokens, no more");
    require(ghostERC20Balances128[rt][pm] == 51097799999999999978180
        && ghostERC20Balances128[ft][pm] == 3251118443455491234456264,
        "SCOPE: the PoolManager holds the core's two vpAMM legs; the stable pool's fiat counts at its hook");
    require(MV_HELD_ONLY_BY(rt, _MetaVifi, pm),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
}

// The vault's books: 400,000 USDC deposited, half of it redeemed and reserved, 90,000 USDC drawn by the registration.
function mvRefusedFeeVaultBooks() {
    require(ghostMvAU256 == 308500000000 && ghostMvTU256 == 1500000000 && ghostMvAResU256 == MV_REFUSED_FEE_RESERVED(),
        "SCOPE: the vault float, the manager's fees of 1,500 USDC and the reservation those three steps leave");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 6100000000,
        "SCOPE: the core's idle USDC, all its books less the 405,000 USDC deposited in the venue");
    require(ghostMvAdapter == 0, "SCOPE: no deprecated adapter");
}

// The first venue on the client's settings, listed an hour after the registration, its loss not marked yet.
function mvRefusedFeeVenue(env e) {
    address venue = ghostMvVenueOne;
    require(ghostMvAycVenuesLength == 1 && ghostMvAycVenuesElements[0] == venue && ghostMvAycListed[venue]
        && !ghostMvAycClosed[venue] && ghostMvAycExemptionSpent,
        "SCOPE: the registry lists the first stand-in alone, still open, and that listing spent the exemption");
    // (config: config.toml ayc.exposure_cap, ayc.max_gain_bps, ayc.max_age, ayc.freeze_window)
    require(ghostMvAycParamsExposureCap256[venue] == 500000000000 && ghostMvAycParamsMaxGainBps256[venue] == 2000
        && ghostMvAycParamsMaxAge256[venue] == 2592000 && ghostMvAycParamsFreezeWindow256[venue] == 604800,
        "SCOPE: the venue's listing values as the deployment's config sets them");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas,
    // ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas, ayc.max_gain_rate_bps)
    require(_MetaVifi.ayc.params[venue].readGas == 280000 && _MetaVifi.ayc.params[venue].writeGas == 690000
        && _MetaVifi.ayc.params[venue].maxGainRateBps == 2000,
        "SCOPE: the venue's gas caps and gain rate at the deployment's config");
    require(ghostMvAycSilentSince256[venue] == 0 && ghostMvAycCapRaisedAt256[venue] == 1794877200
        && ghostMvAycMarked256[venue] == MV_REFUSED_FEE_DEPOSIT(),
        "SCOPE: the venue's watermark still at its deposit, since nobody has marked the loss");
    require(ghostWfVenueAnswers[venue][to_bytes4(0xd3f6ed0f)] && ghostWfVenueAnswers[venue][to_bytes4(0xb11c4eec)]
        && ghostWfVenueAnswers[venue][to_bytes4(0xba5d3078)],
        "SCOPE: the venue answers its value, its price time and its principal");
    require(ghostWfVenueValue[venue] == MV_REFUSED_FEE_VENUE_VALUE()
        && ghostWfVenuePriceTime[venue] == e.block.timestamp
        && ghostWfVenuePrincipal[venue] == MV_REFUSED_FEE_DEPOSIT(),
        "SCOPE: the venue reads half its deposit at a price of this block, its principal still the whole deposit");
    require(currentContract.ayc.roundingBound[venue] == 1 && currentContract.ayc.roundingCovered[venue]
        && currentContract.ayc.roundingLiability == 1 && currentContract.ayc.roundingReserve == 0
        && currentContract.ayc.pendingGain == 0 && _MetaVifi.pendingLossSince(e) == 0,
        "SCOPE: the rounding books as deposits into one venue leave them, no pending gain, and no loss at the raise");
    require(!ghostMvAycListed[ghostMvVenueTwo] &&!ghostMvAycClosed[ghostMvVenueTwo]
        && ghostMvAycParamsExposureCap256[ghostMvVenueTwo] == 0 && ghostMvAycParamsMaxGainBps256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsMaxAge256[ghostMvVenueTwo] == 0 && ghostMvAycParamsFreezeWindow256[ghostMvVenueTwo] == 0
        && ghostMvAycSilentSince256[ghostMvVenueTwo] == 0 && ghostMvAycCapRaisedAt256[ghostMvVenueTwo] == 0
        && ghostMvAycMarked256[ghostMvVenueTwo] == 0,
        "SCOPE: the scene's second venue never listed");
    require(mvRealIsAPlainAddress(venue) && venue != ghostMvOneCurrencyVpammKeyHooks
        && venue != ghostMvOneCurrencySsammKeyHooks && venue != ghostMvOneCurrencyVarqKeyHooks
        && venue != _MetaVifi && venue != _MetaVifi.usdc() && venue != _MetaVifi.poolManager()
        && venue != ghostMvOneCurrencyFt && venue != ghostMvOneCurrencyRt && venue != ghostMvOneCurrencyRwaFiat
        && venue != ghostMvOneCurrencyRateSource,
        "SCOPE: the listed venue is none of the scene's hooks, tokens and other contracts");
}

// What the registration and the deployment fix besides, by the shared helpers.
function mvRefusedFeeRegistration(env e) {
    mvRealPoolKeys();
    mvRealVpammAt(631967695090951409871230669035, 41532, 407584347098855110096319);
    mvRealVpammLedger(51097799999999999978180, 3251118443455491234456264);
    mvRealNothingOpenWithV4();
    mvRealStablePoolSettings();
    mvRealStablePoolSeed();
    mvRealStablePoolClaims();
    env eD;
    mvRealRecordedDepth(eD);
    mvRealFiatHolders();
    mvRealGenesisRate(e);
    mvRealCurrencySettings();
    mvRealNoRent();
    mvRealClocksNeverStarted(e);
    require(ghostMvOneCosignedAtOf256 == 0, "SCOPE: no co-sign given yet");
    mvRealContractsApart();
    mvRealRoles();
    mvRealDeploymentLimits(e);
    mvRealUnreadLimits();
    mvRealCoreOffPrecompiles();
}

// A caller the governance lets take the manager's fee at once, so the call is not refused for want of the right.
function mvRefusedFeeCaller(env e) {
    mvRealHolder(e.msg.sender);
    require(VIFI_GOVERNANCE_ALLOWS(e.msg.sender, _MetaVifi, to_bytes4(sig:collectManagerFee(address,uint256).selector)),
        "SCOPE: the caller has the right to collect the manager's fee at once");
}

// The whole start.
function mvRefusedFeeStart(env e) {
    mvRefusedFeeCurrency(e);
    mvRefusedFeeVaultBooks();
    mvRefusedFeeVenue(e);
    mvRefusedFeeRegistration(e);
    mvRefusedFeeCaller(e);
}
