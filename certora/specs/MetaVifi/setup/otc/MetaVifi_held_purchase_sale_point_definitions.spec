// NGN with its desk open to buy, and a caller who has held the fiat tokens of an 8,000 USDC purchase for 53 days.

import "MetaVifi_same_block_desk_fill_point_definitions.spec";

methods {
    // UNSAFE: the desk's NAV cap never clips the purchase of fiat; a clipped one is not checked
    function OtcLib._clipReverse(OtcLib.Standing memory, uint256, uint256 asked) internal
        returns (uint256) => mvSameBlockWholeFillCVL(asked);
}

// The USDC the caller spent on its fiat tokens, 8,000 USDC in 6 decimals.
definition MV_HELD_USDC_SPENT() returns mathint = 8000000000;

// The fiat tokens it got and sells now, about 11,183,272.84.
definition MV_HELD_FIAT() returns mathint = 11183272844322206468826221;

// The USDC the desk pays for them, 8,030.810236 USDC, the fee of 0.2% taken off.
definition MV_HELD_USDC_FROM_DESK() returns mathint = 8030810236;

// The USDC the hub holds before the sale, and after a whole fill pays its gross of 8,046.904045 USDC.
definition MV_HELD_HUB() returns mathint = 20000000000;
definition MV_HELD_HUB_AFTER_FILL() returns mathint = 11953095955;

// The parked fiat tokens before the sale.
definition MV_HELD_PARKED_FIAT() returns mathint = 49173000001298038655590431;

// The PoolManager's tokens before the sale, the vpAMM's two legs. The stable pool's fiat is in its hook's row.
definition MV_HELD_MANAGER_REDEMPTION() returns mathint = 52288392821999999978180;
definition MV_HELD_MANAGER_FIAT() returns mathint = 3177091339669250467520090;

// NGN on the client's settings 56 days after its registration, its rate still the genesis one.
function mvHeldParameters(env e, bytes32 id) {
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
        && ghostOgCvlAcceptedAt64[ghostMvOneCurrencyRateSource][id] == 1799708400
        && ghostOgCvlTauStale64[ghostMvOneCurrencyRateSource][id] == 259200 && e.block.timestamp == 1799712000,
        "SCOPE: a fresh print at the genesis rate, accepted an hour before the sale");
}

// The desk's posted prices and floors, and its record of the caller's purchase: the street price that purchase found.
function mvHeldDesk(env e, bytes32 id) {
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 1385000000000000000000
        && ghostMvOneOtcFloorZF128 == 0 && ghostMvOneOtcFloorZR128 == 0,
        "SCOPE: the reverse door posted at 1,385, the forward one off, no floor set");
    DataTypes.OtcSnapshot w = _MetaVifi.otcSnapshot(e, id);
    require(e.block.number >= 2289600 && to_mathint(w.blockLow) == (e.block.number - 2289600) % 2^32
        && to_mathint(w.sBlock) == 1413633327423223905080,
        "SCOPE: the desk's last record is the purchase's, 53 days of two-second blocks earlier");
    require(to_mathint(w.mark) == 1413633327423223905080 && to_mathint(w.markTime) == 1795132800,
        "SCOPE: the desk's highest street price, recorded at that purchase");
}

// The books after a registration (v4's rounding kept), an outside sale, a 20,000 USDC hub push and the purchase.
function mvHeldBooks() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostERC20TotalSupply256[ft] == 69491274060438000000000000
        && ghostERC20TotalSupply256[rt] == 52288392822000000000000,
        "SCOPE: the supplies those steps leave, a supply ratio of 1329");
    require(ghostMvOneCurrencySU256 == 102288392822 && ghostMvOneCurrencyHU256 == MV_HELD_HUB()
        && ghostMvOneCurrencyQU256 == 27391215 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: the escrow, the hub and the two trades' fees of 27.39 USDC");
    require(ghostMvOneCurrencyXR256 == MV_HELD_MANAGER_REDEMPTION()
        && ghostMvOneCurrencyZF256 == MV_HELD_PARKED_FIAT() && ghostMvOneCurrencyZR256 == 21820,
        "SCOPE: pooled redemption and parked books after the outside sale, v4's registration rounding kept");
    require(ghostERC20Balances128[ft][_MetaVifi] == MV_HELD_PARKED_FIAT()
        && ghostERC20Balances128[rt][_MetaVifi] == 21820,
        "SCOPE: the core holds the parked fiat and the parked redemption tokens, no more");
    require(ghostERC20Balances128[rt][pm] == MV_HELD_MANAGER_REDEMPTION()
        && ghostERC20Balances128[ft][pm] == MV_HELD_MANAGER_FIAT(),
        "SCOPE: the PoolManager holds the core's two vpAMM legs");
    require(MV_HELD_ONLY_BY(rt, _MetaVifi, pm),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
    require(ghostMvAU256 == 887500000000 && ghostMvTU256 == 2500000000 && ghostMvAResU256 == 0,
        "SCOPE: the vault float a deposit of 1,000,000 USDC, the registration and the hub push leave");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 1012315784037,
        "SCOPE: the core's idle USDC is the sum of its books");
}

// The vpAMM pool where the caller's purchase leaves it, and the stable pool after one swap of 8,000,000 cNGN.
function mvHeldPools() {
    address pm = _MetaVifi.poolManager();
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    // (config: config/ngn.config.toml currency.vpamm.tick_spacing)
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 == 60 && !ghostMvOneCurrencyFtIsCurrency0,
        "UNSAFE: the vpAMM at the config's tick spacing, FT as currency1");
    bytes32 pid = mvTripPoolId();
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 617577958461016263348997199669
        && ghostPoolManagerTick[pm][pid] == 41071
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 407584347098855110096319,
        "SCOPE: the vpAMM where the purchase leaves it, the core's full-range position its only liquidity");
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    // (config: config/ngn.config.toml currency.ssamm.amplification)
    require(ghostSsCvlAmplification256[ssHook] == 1000, "SCOPE: the stable pool's amplification, as the config sets");
    require(ghostMvOneCurrencySsammKeyCurrency0 == ghostMvOneCurrencyFt
        && ghostSsCvlReserve0128[ssHook] == 5957909875148504408063258 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 21954500000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 27909000000000000000000000,
        "SCOPE: the ssAMM's reserves after that swap at the code's own quote, the Issuer's shares unchanged");
    require(readDSsAMMMathCVL(5957909875148504408063258, 21954500000000000000000000, 1000)
        == 27909000000000000000000000,
        "SAFE: the pool's depth after the swap, by its own formula the seed's to the last digit");
    // (config: config/ngn.config.toml currency.theta_min)
    require(ghostMvOneThetaMinOf256 == 100000000000000000,
        "SCOPE: the theta floor of 0.1, as the deployment's config sets");
    vpammPinLedgerCVL(ghostMvOneCurrencyVpammKeyHooks, pid, MV_HELD_MANAGER_REDEMPTION(), MV_HELD_MANAGER_FIAT());
}

// The whole start, and the caller with its fiat tokens and no USDC. The desk's running totals of earlier fills stay
// free here: each rule pins them (mvDeskNeverFilled).
function setupMvHeldPurchaseSale(env e, bytes32 id, bytes data) {
    SETUP_MV(e, e);
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    mvHeldParameters(e, id);
    mvHeldDesk(e, id);
    mvHeldBooks();
    mvHeldPools();
    mvTripSurroundings(e);
    setupPoolManagerUnlocked(pm);
    mvTripNothingOpenWithV4();
    mvSameBlockRegistration(e);
    require(ghostERC20Balances128[usdc][e.msg.sender] == 0
        && ghostERC20Balances128[ghostMvOneCurrencyFt][e.msg.sender] == MV_HELD_FIAT(),
        "SCOPE: the caller holds the fiat tokens of its purchase and no USDC");
    require(data.length == 0, "UNSAFE: no callback data");
}
