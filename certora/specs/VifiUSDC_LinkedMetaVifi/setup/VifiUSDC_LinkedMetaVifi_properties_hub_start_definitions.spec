// A start a real vault and core can hold: epoch 1 priced while NGN's hub held most of the float, then the hub emptied.

import "VifiUSDC_LinkedMetaVifi_properties_mint_point_definitions.spec";

// The steps: a deposit of 1,000,000 USDC, NGN registered, half the shares asked back in epoch 1, 800,000 USDC moved to
// NGN's hub, epoch 1 priced, the 800,000 moved back. Every figure below is worked out by hand from the code.

// The shares asked back, half of the 997,500 the deposit bought once its entry fee of 2,500 USDC was taken.
definition UM_HUB_SHARES_ASKED() returns mathint = 498750 * 10^18;

// The price of a share, 18 decimals, from the vault's value of 997,615.966321 USDC over all 997,500 shares.
definition UM_HUB_PRICE() returns mathint = 1000116256963408404;

// What epoch 1 owes: 498,807.983160 USDC for the shares at that price, less the exit fee.
definition UM_HUB_OWED() returns mathint = 497560963202;

// The exit fee of 25 bps on it, rounded up, which waits: the pricing had no float left for it.
definition UM_HUB_FEE_WAITING() returns mathint = 1247019958;

// What the pricing could set aside: the 907,500 USDC of float less the 800,000 at the hub.
definition UM_HUB_SET_ASIDE() returns mathint = 107500 * 10^6;

// The fees, the epochs and the venue limits as the deployment sets them, and nothing paused.
function umPinTheHubStartSettings(env e) {
    // (config: config.toml vault_epochs.cooldown_seconds, vault_epochs.epoch_length_seconds)
    require(ghostVuCooldown64 == 604800 && ghostVuEpochLength64 == 1209600,
        "SCOPE: a cooldown of 7 days and epochs of 14, as the deployment's config sets");
    // (config: config.toml vault_fees.entry_bps, vault_fees.exit_bps)
    require(ghostVuEntryFeeBps16 == 25 && ghostVuExitFeeBps16 == 25,
        "SCOPE: entry and exit fees of 25 bps, as the deployment's config sets");
    // (config: config.toml vault_fees.management_bps, vault_fees.performance_bps)
    require(ghostVuMgmtFeeBps16 == 0 && ghostVuPerfFeeBps16 == 0,
        "SCOPE: no management or performance fee, as the deployment's config sets");
    // (config: config.toml ayc.ramp.initial_bps, ayc.ramp.step_bps, ayc.ramp.ceiling_bps, ayc.ramp.window)
    require(ghostMvAycRampInitialBps256 == 500 && ghostMvAycRampStepBps256 == 500
        && ghostMvAycRampCeilingBps256 == 4000 && ghostMvAycRampWindow256 == 604800,
        "SCOPE: the limits on a venue's cap at the deployment's config");
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0, "SCOPE: no pause ever set");
    require(ghostMvAycVenuesLength == 0 && !ghostMvAycExemptionSpent && _MetaVifi.ayc.roundingLiability == 0
        && _MetaVifi.ayc.roundingReserve == 0 && _MetaVifi.ayc.pendingGain == 0, "SCOPE: no venue ever listed");
    require(_MetaVifi.pendingLossSinceView(e) == 0 && _MetaVifi.depthNextAtView(e) == 0,
        "SCOPE: no loss waits for a raise, and no depth call was ever made");
}

// The second of the scene's two currency ids, never registered: its row is empty.
function umPinTheOtherCurrencyUnregistered(bytes32 id) {
    require(ghostMvCurrencyFt[id] == 0 && ghostMvCurrencyRt[id] == 0 && !ghostMvCurrencyTerminated[id]
        && ghostMvCurrencySU256[id] == 0 && ghostMvCurrencyHU256[id] == 0 && ghostMvCurrencyQU256[id] == 0
        && ghostMvCurrencyBU256[id] == 0, "SCOPE: the scene's second id is not registered, so its books are empty");
}

// NGN as its registration writes it: the config's settings, the pool keys and the hooks.
function umPinNgnAsRegistered(bytes32 id) {
    // (config: config/ngn.config.toml currency.fee.gamma, currency.fee.alpha_bps)
    require(ghostMvCurrencyGamma256[id] == 2000000000000000 && ghostMvCurrencyAlphaBps256[id] == 10000,
        "SCOPE: the swap fee of 0.2%, all of it to the vault, as the config sets");
    // (config: config/ngn.config.toml currency.genesis.provision, currency.genesis.buffer)
    require(ghostMvCurrencyProvision256[id] == 100000000000 && ghostMvCurrencyBuffer256[id] == 500000000000000000,
        "SCOPE: the provision, and the half of it held as headroom, as the config sets");
    // (config: config/ngn.config.toml currency.8453.premium, zk_oracle.genesis_rate)
    require(ghostMvCurrencyPremium256[id] == 66450000000000000000
        && ghostMvCurrencyGenesisOr256[id] == 1329000000000000000000,
        "SCOPE: the vpAMM's opening premium of 66.45 and the genesis rate of 1,329, as the config sets");
    // (config: config/ngn.config.toml currency.theta_min)
    require(ghostMvThetaMinOf256[id] == 100000000000000000, "SCOPE: the theta floor of 0.1, as the config sets");
    dbCurrencyRegistrationOf(id, _MetaVifi.usdc(), _MetaVifi.poolManager());
    // (config: config/ngn.config.toml currency.vpamm.tick_spacing)
    require(ghostMvCurrencyVpammKeyTickSpacing24[id] == 60 && !ghostMvCurrencyFtIsCurrency0[id],
        "SCOPE: NGN's vpAMM has a tick spacing of 60, its fiat token sorted second");
    require(ghostMvOtcPremiumLimit128[id] == 0 && ghostMvOtcPRev128[id] == 0 && ghostMvOtcFloorZF128[id] == 0
        && ghostMvOtcFloorZR128[id] == 0, "SCOPE: the OTC desk and its floors never set");
}

// Nothing has happened to NGN since: no trade, no fee, no loss, no co-sign, no breach and no defence.
function umPinNgnUntouched(bytes32 id) {
    require(!ghostMvCurrencyTerminated[id] && ghostMvCurrencyLockedD256[id] == 0
        && _MetaVifi.currencies[id].bLossU == 0 && _MetaVifi.currencies[id].sLossU == 0,
        "SCOPE: NGN is live, and no loss was ever written off in it");
    require(ghostMvCurrencyQU256[id] == 0 && ghostMvCurrencyBU256[id] == 0 && ghostMvRentPerShare256[id] == 0,
        "SCOPE: no trade yet, so no fee or rent booked");
    require(ghostMvCosignedAtOf256[id] == 0 && ghostMvPausedUntilOf256[id] == 0
        && ghostMvDefendWindowStartOf256[id] == 0 && ghostMvDefendSpentOf256[id] == 0,
        "SCOPE: no co-sign, no pause, no defend window and no defend spend yet");
    require(!ghostMvThetaClockBelow[id] && ghostMvThetaClockBreachedAt40[id] == 0 && ghostMvThetaClockSince40[id] == 0
        && ghostMvThetaClockHeldSince40[id] == 0 && ghostMvThetaClockBelowFor40[id] == 0
        && ghostMvThetaClockPausedFor40[id] == 0 && ghostMvThetaClockPauseStartedAt40[id] == 0,
        "SCOPE: the theta clock empty, as the registration leaves it");
}

// NGN's books, tokens and pools after the registration and the Issuer's seed, which come in one transaction. The
// vpAMM legs and the parked tokens keep v4's rounding and are not the code's.
function umPinNgnBooks(env e, bytes32 id) {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvCurrencyFt[id];
    address rt = ghostMvCurrencyRt[id];
    require(ghostMvCurrencySU256[id] == 100000000000 && ghostMvCurrencyXR256[id] == 49999999999999999978180
        && ghostMvCurrencyZF256[id] == 49173000000000000000000004 && ghostMvCurrencyZR256[id] == 21820,
        "SCOPE: the escrow a registration leaves; the pooled and parked books with v4's rounding kept");
    require(ghostMvCurrencyHU256[id] == 0, "SCOPE: the hub empty again, its 800,000 USDC moved back to the float");
    require(ghostERC20TotalSupply256[ft] == 66450000000000000000000000
        && ghostERC20TotalSupply256[rt] == 50000000000000000000000,
        "SCOPE: 66,450,000 fiat and 50,000 redemption tokens, as NGN's registration mints them");
    // Two of the token model's five holders have every fiat and every redemption token.
    require(ERC20_ACCOUNT_BOUNDS(ft, _MetaVifi) && ERC20_ACCOUNT_BOUNDS(ft, pm)
        && ghostERC20Balances128[ft][_MetaVifi] == 49173000000000000000000004
        && ghostERC20Balances128[ft][pm] == 17276999999999999999999996,
        "SCOPE: the core holds the parked fiat, the PoolManager the vpAMM's leg and the Issuer's seed of 13,954,500");
    require(ERC20_ACCOUNT_BOUNDS(rt, _MetaVifi) && ERC20_ACCOUNT_BOUNDS(rt, pm)
        && ghostERC20Balances128[rt][_MetaVifi] == 21820 && ghostERC20Balances128[rt][pm] == 49999999999999999978180,
        "SCOPE: the core holds the parked redemption tokens, the PoolManager the vpAMM's leg");
    require(_MetaVifi.genesisDOfView(e, id) == 27909000000000000000000000,
        "SCOPE: the depth recorded at the Issuer's seed, 13,954,500 a side");
    bytes32 pid = ghostPoolManagerPoolId(ghostMvCurrencyVpammKeyCurrency0[id], ghostMvCurrencyVpammKeyCurrency1[id],
        require_uint24(ghostMvCurrencyVpammKeyFee24[id]), require_int24(ghostMvCurrencyVpammKeyTickSpacing24[id]),
        ghostMvCurrencyVpammKeyHooks[id]);
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 645843177804368339026270910302
        && ghostPoolManagerTick[pm][pid] == 41966
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 407584347098855110096319,
        "SCOPE: the vpAMM at its opening premium, the core's full-range position its only liquidity");
    vpammPinLedgerCVL(ghostMvCurrencyVpammKeyHooks[id], pid, 49999999999999999978180, 3322499999999999999999996);
}

// Epoch 1 as the pricing leaves it: the vault deployed at Unix 1793059190, epoch 1 due at 1794873590, its shares gone.
function umPinEpochOnePricedOverTheHub(env e) {
    uint64 epoch = 1;
    uint64 next = 2;
    require(ghostVuEpochIndex64 == 2 && ghostVuSettlementEpoch64 == 1
        && (forall uint64 ep. ghostVuEpochFulfilled[ep] <=> ep == 1),
        "SCOPE: epoch 1 alone is priced and still settling, and epoch 2 is open");
    require(ghostVuEpochSharesRequested256[epoch] == UM_HUB_SHARES_ASKED() && ghostVuEpochPE256[epoch] == UM_HUB_PRICE()
        && ghostVuEpochObligation256[epoch] == UM_HUB_OWED() && ghostVuOutstandingObligation256 == UM_HUB_OWED(),
        "SCOPE: epoch 1 owes what its shares are worth at its price, less the exit fee");
    require(ghostVuEpochPaid256[epoch] == UM_HUB_SET_ASIDE(),
        "SCOPE: epoch 1 paid only what the float held while the hub had the rest");
    require(ghostVuPendingFees256 == UM_HUB_FEE_WAITING() && ghostVuFeeDustWad256 == 0,
        "SCOPE: the exit fee waits, since no float was left for it");
    require(ghostVuEpochClaimedShares256[epoch] == 0 && ghostVuEpochDelivered256[epoch] == 0,
        "SCOPE: nothing of epoch 1 claimed");
    require(ghostVuEpochSharesRequested256[next] == 0 && ghostVuEpochObligation256[next] == 0
        && ghostVuEpochPaid256[next] == 0, "SCOPE: nothing asked or paid in epoch 2");
    require(ghostVuEpochExitFeeBps16[epoch] == 25 && ghostVuEpochExitFeeBps16[next] == 25,
        "SCOPE: both epochs carry the exit fee of 25 bps");
    require(ghostVuEpochCutoffTime64[epoch] == 1794268790 && ghostVuEpochEligibleTime64[epoch] == 1794873590
        && ghostVuEpochCutoffTime64[next] == 1795478390 && ghostVuEpochEligibleTime64[next] == 1796083190,
        "SCOPE: epoch 1 closes 14 days after the deployment, epoch 2 14 days later, each waits 7 more");
    require(ghostVuLastFeeAccrual64 >= 1794873590 && ghostVuLastFeeAccrual64 <= e.block.timestamp
        && e.block.timestamp < 1795478390,
        "SCOPE: the last fee accrual at epoch 1's pricing, once due, and the call before epoch 2 closes");
    require(ghostVuHighWaterMark256 == 10^18, "SCOPE: the high-water mark at one dollar, as the first deposit sets it");
    require(ghostERC20TotalSupply256[_VifiUSDC] == UM_HUB_SHARES_ASKED()
        && ghostERC20Balances128[_VifiUSDC][_VifiUSDC] == 0,
        "SCOPE: the other half of the shares is left, none of it in the vault");
}

// The core's cash after the hub is emptied: the float whole again, and set aside only what the pricing took.
function umPinTheCashAfterTheHub() {
    address usdc = _MetaVifi.usdc();
    require(ghostMvAU256 == 907500000000 && ghostMvAResU256 == UM_HUB_SET_ASIDE() && ghostMvTU256 == 2500000000,
        "SCOPE: the float is the deposit less its fee and NGN's draw of 90,000 USDC, the entry fee is in the purse");
    // The float, the purse and NGN's escrow: every booked dollar is idle, so no loss is read.
    require(ghostERC20Balances128[usdc][_MetaVifi] == 1010000000000 && ghostERC20Balances128[usdc][_VifiUSDC] == 0,
        "SCOPE: the core holds the deposit and the Issuer's 10,000 USDC idle, the vault none");
    // The token model has five holders, their balances adding up to its supply.
    require(ghostErc20AccountsValues[usdc][0] == _MetaVifi && ghostErc20AccountsValues[usdc][1] == _VifiUSDC
        && ghostERC20Balances128[usdc][ghostErc20AccountsValues[usdc][2]] == 0
        && ghostERC20Balances128[usdc][ghostErc20AccountsValues[usdc][3]] == 0
        && ghostERC20Balances128[usdc][ghostErc20AccountsValues[usdc][4]] == 0,
        "SCOPE: no other holder has any USDC, the depositor and the Issuer put in all they had");
}

// Whether an address is none of the core's, the vault's or the scene's own.
function umHubIsApartFromTheCore(address a) returns bool {
    return umMintPointIsItsOwnAddress(a) && a != ghostMvKeeper && a != ghostMvFactory;
}

// NGN's contracts and its Issuer, each an address of its own, and a caller that is none of them.
function umPinTheHubStartAddresses(env e, bytes32 id) {
    address ft = ghostMvCurrencyFt[id];
    address rt = ghostMvCurrencyRt[id];
    address rwaFiat = ghostMvCurrencyRwaFiat[id];
    address rateSource = ghostMvCurrencyRateSource[id];
    address vpHook = ghostMvCurrencyVpammKeyHooks[id];
    address ssHook = ghostMvCurrencySsammKeyHooks[id];
    address varqHook = ghostMvCurrencyVarqKeyHooks[id];
    address issuer = ghostMvCurrencyIssuer[id];
    address caller = e.msg.sender;
    umPinTheMintPointAddresses(e, caller);
    require(umHubIsApartFromTheCore(ft) && umHubIsApartFromTheCore(rt) && umHubIsApartFromTheCore(rwaFiat)
        && umHubIsApartFromTheCore(rateSource) && umHubIsApartFromTheCore(vpHook) && umHubIsApartFromTheCore(ssHook)
        && umHubIsApartFromTheCore(varqHook) && umHubIsApartFromTheCore(issuer),
        "SCOPE: NGN's tokens, hooks, rate source and Issuer are none of the core's or the vault's addresses");
    require(rwaFiat != rateSource && rwaFiat != vpHook && rwaFiat != ssHook && rwaFiat != varqHook,
        "SCOPE: the Issuer's own token is neither a hook nor the rate source");
    require(issuer != ft && issuer != rt && issuer != rwaFiat && issuer != rateSource && issuer != vpHook
        && issuer != ssHook && issuer != varqHook, "SCOPE: the Issuer is none of NGN's contracts");
    require(caller != ft && caller != rt && caller != rwaFiat && caller != rateSource && caller != vpHook
        && caller != ssHook && caller != varqHook, "SCOPE: the caller is none of NGN's contracts");
}

// The whole start.
function umPinTheHubStart(env e) {
    bytes32 id = ghostMvCurrencyIdOne;
    require(ghostMvCurrencyIdOne != ghostMvCurrencyIdTwo && ghostMvCurrencyIdsLength == 1
        && ghostMvCurrencyIdsElements[0] == id, "SCOPE: NGN is the one registered currency");
    umPinTheHubStartSettings(e);
    umPinTheOtherCurrencyUnregistered(ghostMvCurrencyIdTwo);
    umPinNgnAsRegistered(id);
    umPinNgnUntouched(id);
    umPinNgnBooks(e, id);
    umPinEpochOnePricedOverTheHub(e);
    umPinTheCashAfterTheHub();
    umPinTheHubStartAddresses(e, id);
}
