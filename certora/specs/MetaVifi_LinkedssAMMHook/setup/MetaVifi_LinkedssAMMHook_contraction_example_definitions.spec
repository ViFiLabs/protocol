// NGN after its registration and one purchase in the stable pool, the start of the example at a contraction.

import "../../MetaVifi/setup/core/MetaVifi_deployment_bounds.spec";
import "MetaVifi_LinkedssAMMHook_admitted_start_definitions.spec";
import "MetaVifi_LinkedssAMMHook_own_addresses_definitions.spec";

// The fiat tokens the caller sells, one, and the USDC it gets, 0.000714.
definition MS_SALE_FIAT() returns mathint = 1000000000000000000;
definition MS_SALE_USDC() returns mathint = 714;

// The fiat tokens a purchase with 4,000,000 cNGN takes from the stable pool, and what it leaves there.
definition MS_BOUGHT_FIAT() returns mathint = 3999375862906300692800477;
definition MS_STABLE_POOL_FIAT() returns mathint = 9955124137093699307199523;

// The parked fiat tokens before the sale and after it.
definition MS_PARKED_FIAT() returns mathint = 49173000000000000000000004;
definition MS_PARKED_FIAT_AFTER() returns mathint = 49173000000857799318680170;

// The PoolManager's fiat tokens, the vpAMM's leg and the stable pool's reserve, before the sale and after it.
definition MS_MANAGER_FIAT() returns mathint = 13277624137093699307199519;
definition MS_MANAGER_FIAT_AFTER() returns mathint = 13277624184671899988519353;

// Whether one of the scene's token holders is the core or the PoolManager, or holds nothing.
definition MS_HOLDER_HOLDS_NONE(address token, mathint i, address core, address pm) returns bool =
    ghostErc20AccountsValues[token][i] == core || ghostErc20AccountsValues[token][i] == pm
    || ghostERC20Balances128[token][ghostErc20AccountsValues[token][i]] == 0;

// The vpAMM's pool id.
function msExamplePoolId() returns bytes32 {
    return ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
}

// The stable pool's id.
function msExampleStablePoolId() returns bytes32 {
    return ghostPoolManagerPoolId(ghostMvOneCurrencySsammKeyCurrency0, ghostMvOneCurrencySsammKeyCurrency1,
        require_uint24(ghostMvOneCurrencySsammKeyFee24), require_int24(ghostMvOneCurrencySsammKeyTickSpacing24),
        ghostMvOneCurrencySsammKeyHooks);
}

// The currency as the factory registers it: the config's fee, the genesis rate, the pool keys and the hooks.
function msExampleRegistration(env e) {
    require(!ghostMvOneCurrencyTerminated, "SCOPE: the scene's one currency is live");
    // (config: config/ngn.config.toml currency.fee.gamma, currency.fee.alpha_bps)
    require(ghostMvOneCurrencyGamma256 == 2000000000000000 && ghostMvOneCurrencyAlphaBps256 == 10000,
        "SCOPE: the swap fee of 0.2%, all of it to the vault, as the config sets");
    require(ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: no fee or rent booked yet, as registration leaves them");
    // (config: config/ngn.config.toml currency.genesis.provision, currency.genesis.buffer)
    require(ghostMvOneCurrencyProvision256 == 100000000000 && ghostMvOneCurrencyBuffer256 == 500000000000000000,
        "SCOPE: the provision, and the half of it held as headroom, as the config sets");
    // (config: config/ngn.config.toml currency.8453.premium, zk_oracle.genesis_rate)
    require(ghostMvOneCurrencyPremium256 == 66450000000000000000
        && ghostMvOneCurrencyGenesisOr256 == 1329000000000000000000,
        "SCOPE: the vpAMM's opening premium of 66.45 and the genesis rate of 1,329, as the config sets");
    // (config: config/ngn.config.toml zk_oracle.genesis_rate, -, zk_oracle.tau_stale, -)
    require(ghostOgCvlRate256[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 1329000000000000000000
        && ghostOgCvlAcceptedAt64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 1794873600
        && ghostOgCvlTauStale64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 259200
        && e.block.timestamp == 1794877200,
        "SCOPE: the genesis rate of 1,329, accepted an hour before the call and still inside its window");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the OTC desk never set, so no fill");
    dbOneCurrencyRegistration(_MetaVifi.usdc(), _MetaVifi.poolManager());
    dbHookFlags(ghostMvOneCurrencyVpammKeyHooks, DB_VPAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencySsammKeyHooks, DB_SSAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencyVarqKeyHooks, DB_VARQ_HOOK_FLAGS());
    // (config: config/ngn.config.toml currency.vpamm.tick_spacing)
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 == 60 && !ghostMvOneCurrencyFtIsCurrency0,
        "SCOPE: the vpAMM at the config's tick spacing, FT as currency1");
    // (config: config/ngn.config.toml currency.theta_min)
    require(ghostMvOneThetaMinOf256 == 100000000000000000,
        "SCOPE: the theta floor of 0.1, as the deployment's config sets");
    require(ghostMvOneOtcFloorZF128 == 0 && ghostMvOneOtcFloorZR128 == 0, "SCOPE: the OTC floors never set");
    require(ghostMvAdapter == 0, "SCOPE: no deprecated adapter");
}

// The core's books and tokens after a deposit of 1,000,000 USDC and the registration; the purchase moves none.
// The pooled and parked figures keep v4's rounding and are not the code's.
function msExampleBooks() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostERC20TotalSupply256[ft] == 66450000000000000000000000
        && ghostERC20TotalSupply256[rt] == 50000000000000000000000,
        "SCOPE: the supplies the genesis set mints, a supply ratio of 1329");
    require(ghostMvOneCurrencySU256 == 100000000000 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyXR256 == 49999999999999999978180
        && ghostMvOneCurrencyZF256 == MS_PARKED_FIAT() && ghostMvOneCurrencyZR256 == 21820,
        "SCOPE: the escrow a registration leaves; the pooled and parked books with v4's rounding kept");
    require(ghostERC20Balances128[ft][_MetaVifi] == MS_PARKED_FIAT() && ghostERC20Balances128[rt][_MetaVifi] == 21820
        && ghostERC20Balances128[rt][pm] == 49999999999999999978180,
        "SCOPE: the core holds the parked tokens, the PoolManager the vpAMM's redemption tokens");
    require(MS_HOLDER_HOLDS_NONE(rt, 0, _MetaVifi, pm) && MS_HOLDER_HOLDS_NONE(rt, 1, _MetaVifi, pm)
        && MS_HOLDER_HOLDS_NONE(rt, 2, _MetaVifi, pm) && MS_HOLDER_HOLDS_NONE(rt, 3, _MetaVifi, pm)
        && MS_HOLDER_HOLDS_NONE(rt, 4, _MetaVifi, pm),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
    require(ghostMvAU256 == 907500000000 && ghostMvTU256 == 2500000000 && ghostMvAResU256 == 0,
        "SCOPE: the vault float a deposit of 1,000,000 USDC and the registration leave, nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 1010000000000,
        "SCOPE: the core's idle USDC is the sum of its books");
}

// The vpAMM near genesis at the config's premium of 66.45, v4's rounding kept in its legs.
function msExampleVpamm() {
    address pm = _MetaVifi.poolManager();
    bytes32 pid = msExamplePoolId();
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 645843177804368339026270910302
        && ghostPoolManagerTick[pm][pid] == 41966
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 407584347098855110096319,
        "SCOPE: the vpAMM at one price, the core's full-range position its only liquidity");
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    require(ghostPoolManagerCurrencyDelta[pm][_MetaVifi][ghostMvOneCurrencyFt] == 0
        && ghostPoolManagerCurrencyDelta[pm][_MetaVifi][ghostMvOneCurrencyRt] == 0,
        "SCOPE: the core owes the PoolManager nothing and is owed nothing, as every earlier call leaves it");
    require(ghostOptimalR(1000000000000000000, 50000000000000000000333, 3322500000000000000022149,
        1329000000000000000000) == 716614711610956, "SAFE: the exit root the code computes at these books");
    vpammPinLedgerCVL(ghostMvOneCurrencyVpammKeyHooks, pid, 49999999999999999978180, 3322499999999999999999996);
}

// The stable pool, run as code: the Issuer's seed of 13,954,500 a side, then the purchase with 4,000,000 cNGN.
function msExampleStablePool(env e, address issuer) {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    // (config: config/ngn.config.toml currency.ssamm.amplification)
    require(_ssAMMHook.amplification() == 1000, "SCOPE: the stable pool's amplification, as the config sets");
    // (config: config/ngn.config.toml currency.rwaFiat.decimals)
    require(ghostERC20Decimals8[rwaFiat] == 6, "SCOPE: the Issuer's own token has 6 decimals, as the config sets");
    require(ghostMvOneCurrencySsammKeyCurrency0 == ft
        && ghostSsReserveZero128 == MS_STABLE_POOL_FIAT() && ghostSsWadScaleZero64 == 1
        && ghostSsReserveOne128 == 17954500000000 && ghostSsWadScaleOne64 == 1000000000000,
        "SCOPE: the two reserves after the purchase at the code's own quote, the FT sorted first");
    require(ghostSsTotalShares256 == 27909000000000000000000000 && ghostSsShares256[0] == 1000
        && issuer != 0 && ghostSsShares256[issuer] == 27908999999999999999999000,
        "SCOPE: the seed's shares, the Issuer's but the locked minimum");
    require(ghostSsTotalPending256 == 0 && ghostSsPendingShares256[issuer] == 0 && ghostSsUnlockAt256[issuer] == 0
        && ghostSsEscrowTotalZero128 == 0 && ghostSsEscrowTotalOne128 == 0,
        "SCOPE: no exit from the stable pool waiting and nothing held back from one");
    require(ghostMvOneRentPerShare256 == 0 && ghostSsRentDebtOf256[issuer] == 0
        && ghostSsRentPendingOf256[issuer] == 0,
        "SCOPE: no rent accrued, since the vault takes the whole fee");
    require(ghostERC20Balances128[ft][pm] == MS_MANAGER_FIAT()
        && ghostERC20Balances128[rwaFiat][pm] == 17954500000000,
        "SCOPE: the PoolManager holds the vpAMM's fiat leg and the stable pool's two reserves");
    require(ghostERC6909Balances128[pm][_ssAMMHook][require_uint256(to_mathint(ft))] == MS_STABLE_POOL_FIAT()
        && ghostERC6909Balances128[pm][_ssAMMHook][require_uint256(to_mathint(rwaFiat))] == 17954500000000,
        "SCOPE: the hook's claims in the PoolManager are the stable pool's two reserves");
    require(ghostERC20Allowances256[ft][_MetaVifi][_ssAMMHook] == 0
        && ghostERC20Allowances256[rwaFiat][_MetaVifi][_ssAMMHook] == 0,
        "SCOPE: no allowance from the core to the hook");
    require(readDSsAMMMathCVL(9955124137093699307199523, 17954500000000000000000000, 1000)
        == 27909000000000000000000000,
        "SAFE: the pool's depth after the purchase, by its own formula the seed's to the last digit");
    require(_MetaVifi.genesisDOfView(e, ghostMvCurrencyIdOne) == 27909000000000000000000000,
        "SCOPE: the depth recorded at the seed is the seed's own");
}

// The list and the two pinned venues' parameters, empty: nothing was listed, or a delisting deleted it.
function msExampleNoVenueOnTheList() {
    address one = ghostMvVenueOne;
    address two = ghostMvVenueTwo;
    require(ghostMvAycVenuesElements[0] == 0 && ghostMvAycVenuesElements[1] == 0, "SCOPE: an empty venue list");
    require(ghostMvAycParamsExposureCap256[one] == 0 && ghostMvAycParamsExposureCap256[two] == 0
        && ghostMvAycParamsMaxGainBps256[one] == 0 && ghostMvAycParamsMaxGainBps256[two] == 0
        && ghostMvAycParamsMaxAge256[one] == 0 && ghostMvAycParamsMaxAge256[two] == 0
        && ghostMvAycParamsFreezeWindow256[one] == 0 && ghostMvAycParamsFreezeWindow256[two] == 0
        && ghostMvAycSilentSince256[one] == 0 && ghostMvAycSilentSince256[two] == 0,
        "SCOPE: no parameters and no silence recorded for a venue off the list");
}

// The same where no venue was ever listed.
function msExampleNoVenueEver() {
    msExampleNoVenueOnTheList();
    require(!ghostMvAycExemptionSpent && ghostMvAycCapRaisedAt256[ghostMvVenueOne] == 0
        && ghostMvAycCapRaisedAt256[ghostMvVenueTwo] == 0,
        "SCOPE: the first listing's exemption unspent, and no cap ever raised");
}

// No pause, no breach of the theta floor, no defence, no venue and no street price recorded yet.
function msExampleNothingElseHappened(env e) {
    dbOneCurrencyClockState(e);
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvOnePausedUntilOf256 == 0,
        "SCOPE: no pause ever set");
    require(ghostMvOneCosignedAtOf256 == 0 && ghostMvOneDefendWindowStartOf256 == 0 && ghostMvOneDefendSpentOf256 == 0,
        "SCOPE: no co-sign, no defend window and no defend spend yet");
    require(!ghostMvOneThetaClockBelow && ghostMvOneThetaClockBreachedAt40 == 0 && ghostMvOneThetaClockSince40 == 0
        && ghostMvOneThetaClockHeldSince40 == 0 && ghostMvOneThetaClockBelowFor40 == 0
        && ghostMvOneThetaClockPausedFor40 == 0 && ghostMvOneThetaClockPauseStartedAt40 == 0,
        "SCOPE: the theta clock empty, as registration leaves it");
    require(ghostMvAycVenuesLength == 0, "UNSAFE: no venue listed, as the Base deployment's approved list is empty");
    require(!ghostMvAycListed[ghostMvVenueOne] && !ghostMvAycListed[ghostMvVenueTwo]
        && !ghostMvAycClosed[ghostMvVenueOne] && !ghostMvAycClosed[ghostMvVenueTwo]
        && ghostMvAycMarked256[ghostMvVenueOne] == 0 && ghostMvAycMarked256[ghostMvVenueTwo] == 0,
        "SCOPE: the two pinned venues' rows empty, neither ever listed");
    msExampleNoVenueEver();
    DataTypes.OtcSnapshot w = _MetaVifi.otcSnapshot(e, ghostMvCurrencyIdOne);
    require(w.blockLow == 0 && w.sBlock == 0 && w.mark == 0 && w.markTime == 0,
        "SCOPE: the desk's record still empty, as the registration leaves it");
}

// The stable pool in v4, which keeps the price it opened at: the hook takes every swap whole and refuses liquidity.
function msExampleStablePoolInV4() {
    address pm = _MetaVifi.poolManager();
    bytes32 pid = msExampleStablePoolId();
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 79228162514264337593543
        && ghostPoolManagerTick[pm][pid] == -276325,
        "SCOPE: the parity price the factory opens the pool at, the FT first and 6 decimals beside its 18");
    require(ghostPoolManagerLiquidity128[pm][pid] == 0 && ghostPoolManagerLpFee24[pm][pid] == 0,
        "SCOPE: no v4 liquidity and no v4 fee in the pool, as the factory opens it");
}

// The limits the constructors take, who opened and bound the hook, and the stable pool as the factory opened it.
function msExampleDeploymentLimits(env e) {
    requireMsHookBoundByTheFactory();
    msExampleStablePoolInV4();
    // (config: config.toml termination.grace_window, termination.theta_min_ceiling)
    require(_MetaVifi.i_graceWindow == 604800 && _MetaVifi.i_thetaMinCeiling == 500000000000000000,
        "SCOPE: the core's grace window and theta ceiling at the deployment's config");
    // (config: config.toml governance.windows.pending_loss_window)
    require(_MetaVifi.i_pendingLossWindow == 604800, "SCOPE: the core's loss window at the deployment's config");
    // (config: config/ngn.config.toml currency.ssamm.commitment_lock)
    require(_ssAMMHook.commitmentLock(e) == 604800, "SCOPE: the seven days an exit waits, as the config sets");
    // (config: config.toml ayc.ramp.initial_bps, ayc.ramp.step_bps, ayc.ramp.ceiling_bps, ayc.ramp.window)
    require(ghostMvAycRampInitialBps256 == 500 && ghostMvAycRampStepBps256 == 500
        && ghostMvAycRampCeilingBps256 == 4000 && ghostMvAycRampWindow256 == 604800,
        "SCOPE: the limits on a venue's cap at the deployment's config");
    // (config: config.toml termination.theta_min_floor, core.rr_max, governance.windows.pause_max)
    require(_MetaVifi.thetaMinFloor() == 10000000000000000 && _MetaVifi.rrMax(e) == 1500000000000000000
        && _MetaVifi.pauseMax(e) == 604800,
        "SCOPE: the core's constructor values at the deployment's config");
    // (config: config.toml governance.windows.defend_window, governance.caps.defend_cap_bps)
    require(_MetaVifi.defendWindow(e) == 86400 && _MetaVifi.defendCapBps(e) == 2500,
        "SCOPE: the defend window and cap at the deployment's config");
}

// An address a user can have: no precompile, no library of the core and none of the scene's contracts and roles.
function msExampleIsAUser(address a) returns bool {
    return to_mathint(a) > 65535 && !DB_CORE_LIBRARY(a) && a != _MetaVifi && a != _ssAMMHook && a != _HelperCVL
        && a != _MetaVifi.usdc() && a != _MetaVifi.poolManager()
        && a != ghostMvOneCurrencyFt && a != ghostMvOneCurrencyRt && a != ghostMvOneCurrencyRwaFiat
        && a != ghostMvOneCurrencyVpammKeyHooks && a != ghostMvOneCurrencyVarqKeyHooks
        && a != ghostMvOneCurrencyRateSource && a != ghostMvVenueOne && a != ghostMvVenueTwo
        && a != ghostMvKeeper && a != ghostMvFactory && a != ghostMvVault;
}

// The token model has five holders a token and three a claim, their balances adding up to its supply. A pinned holder
// must be among them: one left out holds its tokens on top of the supply, which no ERC20 allows.
function msExampleHolders(address user) {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    require(ERC20_ACCOUNT_BOUNDS(ft, _MetaVifi) && ERC20_ACCOUNT_BOUNDS(ft, pm) && ERC20_ACCOUNT_BOUNDS(ft, user),
        "SCOPE: the core, the PoolManager and the user are three of the fiat token's five holders");
    require(ERC20_ACCOUNT_BOUNDS(rt, _MetaVifi) && ERC20_ACCOUNT_BOUNDS(rt, pm)
        && ERC20_ACCOUNT_BOUNDS(rwaFiat, _MetaVifi) && ERC20_ACCOUNT_BOUNDS(rwaFiat, pm),
        "SCOPE: the core and the PoolManager are two of the five holders of the currency's other two tokens");
    require(ERC20_ACCOUNT_BOUNDS(_MetaVifi.usdc(), _MetaVifi), "SCOPE: the core is one of the five holders of USDC");
    require(ERC6909_ACCOUNT_BOUNDS(pm, require_uint256(to_mathint(ft)), _ssAMMHook)
        && ERC6909_ACCOUNT_BOUNDS(pm, require_uint256(to_mathint(rwaFiat)), _ssAMMHook),
        "SCOPE: the stable pool's hook is one of the three holders of each of its two claims in the PoolManager");
}

// No row of an address the start does not name: the PoolManager holds the two pools' money exactly, so a stranger's
// claim would have nothing behind it.
function msExampleNoStrangersRows() {
    address pm = _MetaVifi.poolManager();
    uint256 ftClaim = require_uint256(to_mathint(ghostMvOneCurrencyFt));
    uint256 rwaFiatClaim = require_uint256(to_mathint(ghostMvOneCurrencyRwaFiat));
    require(ghostERC6909TotalSupply256[pm][ftClaim] == ghostERC6909Balances128[pm][_ssAMMHook][ftClaim]
        && ghostERC6909TotalSupply256[pm][rwaFiatClaim] == ghostERC6909Balances128[pm][_ssAMMHook][rwaFiatClaim],
        "SCOPE: the hook holds every claim on the two tokens in the PoolManager");
    require(SS_PENDING_SHARES_SUM() == ghostSsTotalPending256,
        "SCOPE: the waiting exit requests add up to the pool's own total");
    require(SS_ESCROW_ZERO_SUM() == 0 && SS_ESCROW_ONE_SUM() == 0,
        "SCOPE: nothing is held back for anyone from an earlier exit");
}

// The whole start, with the caller of the purchase as the caller here.
// UNSAFE: start worked out by hand; no run plays the steps before it
function setupMsExampleStart(env e, address issuer) {
    msExampleRegistration(e);
    msExampleBooks();
    msExampleVpamm();
    msExampleStablePool(e, issuer);
    msExampleNothingElseHappened(e);
    msExampleDeploymentLimits(e);
    msExampleHolders(e.msg.sender);
    msExampleNoStrangersRows();
    msEveryContractApart();
    require(msExampleIsAUser(e.msg.sender) && msExampleIsAUser(issuer) && issuer != e.msg.sender,
        "SCOPE: the caller and the Issuer are two users of their own");
    require(issuer == ghostMvOneCurrencyIssuer, "SCOPE: the Issuer is the one the registration records");
    require(ghostERC20Balances128[ghostMvOneCurrencyFt][e.msg.sender] == MS_BOUGHT_FIAT(),
        "SCOPE: the caller holds the fiat tokens the purchase gave it, all there are outside the pools");
}

// That start, and the caller selling one fiat token for itself.
function setupMsContractionExample(env e, address issuer, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMsExampleStart(e, issuer);
    require(id == ghostMvCurrencyIdOne && amount == 0 - MS_SALE_FIAT() && recipient == e.msg.sender,
        "SCOPE: the caller sells one fiat token exact in, paid to itself");
    require(data.length == 0, "UNSAFE: no callback data");
}

// v4's answer to the sale's purchase of 0.000716 redemption tokens, and a caller that pays what it owes, no more.
function msExampleAnswers() {
    address pm = _MetaVifi.poolManager();
    bytes32 pid = msExamplePoolId();
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 645843187052842777622979485802
        && ghostPoolManagerTick[pm][pid] == 41966
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319,
        "TRUSTED: v4 leaves the pool at its own price and tick after the purchase, the liquidity unchanged");
    require(ghostERC20Balances128[ghostMvOneCurrencyFt][pm] == MS_MANAGER_FIAT_AFTER(),
        "TRUSTED: v4 charges the fiat tokens its curve asks for the purchase");
    require(ghostERC20Balances128[ghostMvOneCurrencyFt][_MetaVifi] == MS_PARKED_FIAT_AFTER()
        && ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 1010000000000 - MS_SALE_USDC(),
        "SCOPE: the caller pays the one fiat token it owes and gives nothing else");
}
