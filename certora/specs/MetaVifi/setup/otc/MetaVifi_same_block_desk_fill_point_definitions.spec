// NGN with its desk open, in a block where a holder has already sold fiat tokens, and a buyer with 100 USDC.

import "../currency/MetaVifi_round_trip_rate_rise_point_definitions.spec";
import "../core/MetaVifi_real_registration_definitions.spec";

methods {
    // SCOPE: no newer print waits at the gate
    function _.isPending(bytes32) external => ALWAYS(false) UNRESOLVED;

    // UNSAFE: the desk can always value its earlier fills; a fill refused because it cannot is not checked
    function OtcLib._standing(address, mapping(bytes32 => DataTypes.Currency) storage, bytes32) internal
        returns (OtcLib.Standing memory) => mvSameBlockStandingCVL();

    // UNSAFE: the desk's NAV cap never clips the fill; a clipped fill is not checked
    function OtcLib._clipForward(OtcLib.Standing memory, uint256, uint256, uint256 asked) internal
        returns (uint256) => mvSameBlockWholeFillCVL(asked);
}

// The desk's standing: one that computes, its figures free, since only the cap above reads them.
function mvSameBlockStandingCVL() returns OtcLib.Standing {
    OtcLib.Standing s;
    require(s.ok, "UNSAFE: the standing computes, as it does with one currency at a nonzero rate and no earlier fill");
    return s;
}

function mvSameBlockWholeFillCVL(uint256 asked) returns uint256 {
    return asked;
}

// The USDC the buyer spends, 100 USDC in 6 decimals.
definition MV_SAME_BLOCK_USDC_IN() returns mathint = 100000000;

// The USDC a whole fill books in the hub, the fee of 0.2% taken off.
definition MV_SAME_BLOCK_HUB_AFTER_FILL() returns mathint = 99800000;

// The Allocator's forward price, 1,390 fiat tokens a dollar: the desk is open from there up.
definition MV_SAME_BLOCK_DESK_PRICE() returns uint256 = 1390000000000000000000;

// The street price the block opened at, before the sale, about 1,394.14 fiat tokens a dollar.
definition MV_SAME_BLOCK_OPENING_PRICE() returns mathint = 1394143252388333680742;

// The fiat tokens the desk gives for the 100 USDC, about 139,135.50.
definition MV_SAME_BLOCK_FIAT_FROM_DESK() returns mathint = 139135496588355701338051;

// The fiat tokens the same purchase gives with the desk shut, about 139,226.59, the pool's part of them.
definition MV_SAME_BLOCK_FIAT_WITHOUT_DESK() returns mathint = 139226593804014912947165;
definition MV_SAME_BLOCK_FIAT_FROM_POOL() returns mathint = 6592393804014912947165;

// The PoolManager's tokens before the purchase, the vpAMM's two legs. The stable pool's fiat is in its hook's row.
definition MV_SAME_BLOCK_MANAGER_REDEMPTION() returns mathint = 50098999999999999978180;
definition MV_SAME_BLOCK_MANAGER_FIAT() returns mathint = 3315934449789416954430225;

// NGN on the client's settings four days after its registration, its rate still the genesis one.
function mvSameBlockParameters(env e, bytes32 id) {
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated && id == ghostMvCurrencyIdOne,
        "UNSAFE: one currency registered, and live");
    // (config: config/ngn.config.toml currency.fee.gamma, currency.fee.alpha_bps)
    require(ghostMvOneCurrencyGamma256 == 2000000000000000 && ghostMvOneCurrencyAlphaBps256 == 10000,
        "UNSAFE: only the client's 20 bps swap fee is checked, all of it to the vault");
    // (config: config/ngn.config.toml currency.genesis.provision, currency.genesis.buffer)
    require(ghostMvOneCurrencyProvision256 == 100000000000 && ghostMvOneCurrencyBuffer256 == 500000000000000000,
        "SCOPE: the provision of 100,000 USDC and the half of it held as headroom, as the config sets");
    // (config: config/ngn.config.toml currency.8453.premium, zk_oracle.genesis_rate)
    require(ghostMvOneCurrencyPremium256 == 66450000000000000000
        && ghostMvOneCurrencyGenesisOr256 == 1329000000000000000000,
        "SCOPE: the vpAMM's opening premium of 66.45 and the genesis rate of 1,329, as the config sets");
    // (config: config/ngn.config.toml zk_oracle.genesis_rate, -, zk_oracle.tau_stale, -)
    require(ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id] == 1329000000000000000000
        && ghostOgCvlAcceptedAt64[ghostMvOneCurrencyRateSource][id] == 1795215600
        && ghostOgCvlTauStale64[ghostMvOneCurrencyRateSource][id] == 259200 && e.block.timestamp == 1795219200,
        "SCOPE: a rate still at the genesis rate, accepted an hour before the purchase");
}

// The desk's posted prices and floors, and its record of the block: the street price before the sale.
function mvSameBlockDesk(env e, bytes32 id, uint256 deskPrice) {
    require(ghostMvOneOtcPremiumLimit128 == to_mathint(deskPrice) && ghostMvOneOtcPRev128 == 0
        && ghostMvOneOtcFloorZF128 == 500000000000000000 && ghostMvOneOtcFloorZR128 == 0,
        "SCOPE: the forward door at the caller's price, the reverse one off, half the genesis parked fiat kept back");
    DataTypes.OtcSnapshot w = _MetaVifi.otcSnapshot(e, id);
    require(to_mathint(w.blockLow) == e.block.number % 2^32 && to_mathint(w.sBlock) == MV_SAME_BLOCK_OPENING_PRICE(),
        "SCOPE: the desk recorded the street price at the sale, the block's first call");
    require(to_mathint(w.mark) == 1395449999999999999999 && to_mathint(w.markTime) == 1795132800,
        "SCOPE: the desk's highest street price, recorded at the purchase a day earlier");
}

// The books after registration (v4's rounding kept), a 500 USDC purchase a day ago and this block's 399.2 USDC sale.
function mvSameBlockBooks() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostERC20TotalSupply256[ft] == 66581571000000000000000000
        && ghostERC20TotalSupply256[rt] == 50099000000000000000000,
        "SCOPE: the supplies those three steps leave, a supply ratio of 1329");
    require(ghostMvOneCurrencySU256 == 100099000000 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyQU256 == 1800000 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: the escrow and the two trades' fees of 1.80 USDC, no hub");
    require(ghostMvOneCurrencyXR256 == MV_SAME_BLOCK_MANAGER_REDEMPTION()
        && ghostMvOneCurrencyZF256 == 49173000000000000000000004 && ghostMvOneCurrencyZR256 == 21820,
        "SCOPE: the pooled redemption tokens, and the parked books near genesis with v4's rounding");
    require(ghostERC20Balances128[ft][_MetaVifi] == 49173000000000000000000004
        && ghostERC20Balances128[rt][_MetaVifi] == 21820,
        "SCOPE: the core holds the parked fiat and the parked redemption tokens, no more");
    require(ghostERC20Balances128[rt][pm] == MV_SAME_BLOCK_MANAGER_REDEMPTION()
        && ghostERC20Balances128[ft][pm] == MV_SAME_BLOCK_MANAGER_FIAT(),
        "SCOPE: the PoolManager holds the core's two vpAMM legs");
    require(MV_HELD_ONLY_BY(rt, _MetaVifi, pm),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
    require(ghostMvAU256 == 9750000000 && ghostMvTU256 == 250000000 && ghostMvAResU256 == 0,
        "UNSAFE: the vault float two deposits of 50,000 USDC and the registration leave, nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 110100800000,
        "SCOPE: the core's idle USDC is the sum of its books");
}

// The vpAMM pool where the sale leaves it, and the stable pool at the Issuer's seed, which nobody has traded.
function mvSameBlockPools() {
    address pm = _MetaVifi.poolManager();
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    // (config: config/ngn.config.toml currency.vpamm.tick_spacing)
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 == 60 && !ghostMvOneCurrencyFtIsCurrency0,
        "UNSAFE: the vpAMM at the config's tick spacing, FT as currency1");
    bytes32 pid = mvTripPoolId();
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 644566935272528732136648853496
        && ghostPoolManagerTick[pm][pid] == 41927
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 407584347098855110096319,
        "SCOPE: the vpAMM where the sale leaves it, the core's full-range position its only liquidity");
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    // (config: config/ngn.config.toml currency.ssamm.amplification)
    require(ghostSsCvlAmplification256[ssHook] == 1000, "SCOPE: the stable pool's amplification, as the config sets");
    require(ghostMvOneCurrencySsammKeyCurrency0 == ghostMvOneCurrencyFt
        && ghostSsCvlReserve0128[ssHook] == 13954500000000000000000000 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 13954500000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 27909000000000000000000000,
        "SCOPE: the ssAMM at the Issuer's genesis seed, the FT sorted first, both legs at par");
    // (config: config/ngn.config.toml currency.theta_min)
    require(ghostMvOneThetaMinOf256 == 100000000000000000,
        "SCOPE: the theta floor of 0.1, as the deployment's config sets");
    vpammPinLedgerCVL(ghostMvOneCurrencyVpammKeyHooks, pid,
        MV_SAME_BLOCK_MANAGER_REDEMPTION(), MV_SAME_BLOCK_MANAGER_FIAT());
}

// The rest a real registration sets: the stable pool, the addresses and the limits.
function mvSameBlockRegistration(env e) {
    mvRealStablePoolSettings();
    mvRealStablePoolClaims();
    mvRealRecordedDepth(e);
    mvRealContractsApart();
    mvRealRoles();
    mvRealHolder(e.msg.sender);
    mvRealDeploymentLimits(e);
    // (config: config.toml fees.max_gamma)
    require(ghostViFiFactoryMaxGamma == 50000000000000000,
        "SCOPE: the factory's ceiling on a currency's fee at the deployment's config");
}

// The whole start, the desk's forward price the rule's own, and a buyer with 100 USDC and no fiat tokens. The desk's
// running totals of earlier fills stay free here: a rule whose purchase the desk fills pins them (mvDeskNeverFilled).
function setupMvSameBlockPurchase(env e, bytes32 id, uint256 deskPrice, bytes data) {
    SETUP_MV(e, e);
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    mvSameBlockParameters(e, id);
    mvSameBlockDesk(e, id, deskPrice);
    mvSameBlockBooks();
    mvSameBlockPools();
    mvTripSurroundings(e);
    setupPoolManagerUnlocked(pm);
    mvTripNothingOpenWithV4();
    mvSameBlockRegistration(e);
    mvRealFiatHolders();
    require(ghostERC20Balances128[usdc][e.msg.sender] == MV_SAME_BLOCK_USDC_IN()
        && ghostERC20Balances128[ghostMvOneCurrencyFt][e.msg.sender] == 0,
        "SCOPE: the caller holds the 100 USDC it spends and no fiat tokens");
    require(data.length == 0, "UNSAFE: no callback data");
}

// v4's answer when the whole 99.8 USDC mints and sells its redemption tokens; another sale keeps the model's answer.
function mvSameBlockPoolAnswers() {
    address pm = _MetaVifi.poolManager();
    bytes32 pid = mvTripPoolId();
    require(ghostERC20Balances128[ghostMvOneCurrencyRt][pm]
        == MV_SAME_BLOCK_MANAGER_REDEMPTION() + 99800000000000000000
        => ghostERC20Balances128[ghostMvOneCurrencyFt][pm]
            == MV_SAME_BLOCK_MANAGER_FIAT() - MV_SAME_BLOCK_FIAT_FROM_POOL()
        && ghostPoolManagerSqrtPriceX96[pm][pid] == 643285474756735558445907034565
        && ghostPoolManagerTick[pm][pid] == 41887
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319,
        "TRUSTED: v4 pays what its curve gives for that sale and leaves the pool at its own price and tick");
}
