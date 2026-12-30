// NGN with its desk open to buy, before and a day after one caller lifts the street price inside one transaction.

import "MetaVifi_held_purchase_sale_cuts.spec";

// The fiat tokens the holder sells, 1,000,000.
definition MV_LIFT_SALE() returns mathint = 1000000000000000000000000;

// The USDC in the desk's hub before the sale, and after a whole fill pays its gross of 716.614712 USDC.
definition MV_LIFT_HUB() returns mathint = 20000000000;
definition MV_LIFT_HUB_AFTER_FILL() returns mathint = 19283385288;

// The USDC the sale pays: 715.181482 from the desk before the trades, 714.665556 from the core's own exit after them.
definition MV_LIFT_USDC_FROM_DESK() returns mathint = 715181482;
definition MV_LIFT_USDC_FROM_EXIT() returns mathint = 714665556;

// The parked fiat tokens near genesis: v4's figure, 4 raw units over what the code's registration parks.
definition MV_LIFT_PARKED_FIAT() returns mathint = 49173000000000000000000004;

// The PoolManager's fiat tokens after the sale leaves through the pool.
definition MV_LIFT_MANAGER_FIAT_AFTER_EXIT() returns mathint = 3371830239140117038973973;

// The posted prices, and the reverse door the one that is open.
function mvLiftDeskPrices() {
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 1385000000000000000000
        && ghostMvOneOtcFloorZF128 == 0 && ghostMvOneOtcFloorZR128 == 0,
        "SCOPE: the reverse door posted at 1,385, the forward one off, no floor set");
}

// The books at one of the two starts: the hub push behind it, and the holder's 1,000 USDC beside its fiat tokens.
function mvLiftBooks(env e, mathint ftSupply, mathint rtSupply, mathint escrow, mathint fees, mathint pooledRt,
    mathint parkedFt, mathint managerFt, mathint holderFt)
{
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostERC20TotalSupply256[ft] == ftSupply && ghostERC20TotalSupply256[rt] == rtSupply,
        "SCOPE: the supplies the steps leave, a supply ratio of 1329");
    require(ghostMvOneCurrencySU256 == escrow && ghostMvOneCurrencyHU256 == MV_LIFT_HUB()
        && ghostMvOneCurrencyQU256 == fees && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: the escrow and the fees the steps leave, and a hub of 20,000 USDC");
    require(ghostMvOneCurrencyXR256 == pooledRt && ghostMvOneCurrencyZF256 == parkedFt
        && ghostMvOneCurrencyZR256 == 21820,
        "SCOPE: the pooled redemption tokens and the parked books the steps leave");
    require(ghostERC20Balances128[ft][_MetaVifi] == parkedFt && ghostERC20Balances128[rt][_MetaVifi] == 21820,
        "SCOPE: the core holds the parked fiat and the parked redemption tokens, no more");
    require(ghostERC20Balances128[rt][pm] == pooledRt && ghostERC20Balances128[ft][pm] == managerFt,
        "SCOPE: the PoolManager holds the core's two vpAMM legs");
    require(MV_HELD_ONLY_BY(rt, _MetaVifi, pm),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
    require(ghostMvAU256 == 887500000000 && ghostMvTU256 == 2500000000 && ghostMvAResU256 == 0,
        "SCOPE: the vault float a deposit of 1,000,000 USDC, the registration and the hub push leave");
    require(ghostERC20Balances128[usdc][_MetaVifi] == 1010000000000,
        "SCOPE: the core's idle USDC is the sum of its books");
    require(ghostERC20Balances128[usdc][e.msg.sender] == 1000000000
        && ghostERC20Balances128[ft][e.msg.sender] == holderFt,
        "SCOPE: the holder has its 1,000 USDC and the fiat tokens the steps leave it");
    mvRealVpammLedger(pooledRt, managerFt);
}

// The stable pool after one swap of 4,000,000 cNGN, and what the vpAMM shares at both starts.
function mvLiftPools() {
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    // (config: config/ngn.config.toml currency.vpamm.tick_spacing)
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 == 60 && !ghostMvOneCurrencyFtIsCurrency0,
        "UNSAFE: the vpAMM at the config's tick spacing, FT as currency1");
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    // (config: config/ngn.config.toml currency.ssamm.amplification)
    require(ghostSsCvlAmplification256[ssHook] == 1000, "SCOPE: the stable pool's amplification, as the config sets");
    require(ghostMvOneCurrencySsammKeyCurrency0 == ghostMvOneCurrencyFt
        && ghostSsCvlReserve0128[ssHook] == 9955124137093699307199523 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 17954500000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 27909000000000000000000000,
        "SCOPE: the ssAMM's reserves after that swap at the code's own quote, the Issuer's shares unchanged");
    require(readDSsAMMMathCVL(9955124137093699307199523, 17954500000000000000000000, 1000)
        == 27909000000000000000000000,
        "SAFE: the pool's depth after the swap, by its own formula the seed's to the last digit");
    // (config: config/ngn.config.toml currency.theta_min)
    require(ghostMvOneThetaMinOf256 == 100000000000000000,
        "SCOPE: the theta floor of 0.1, as the deployment's config sets");
}

// What both starts share. The desk's running totals of earlier fills stay free here: a rule that
// needs a fresh desk pins them (mvDeskNeverFilled).
function mvLiftSharedStart(env e, bytes32 id, bytes data) {
    SETUP_MV(e, e);
    mvSameBlockParameters(e, id);
    mvLiftDeskPrices();
    mvLiftPools();
    mvTripSurroundings(e);
    setupPoolManagerUnlocked(_MetaVifi.poolManager());
    mvTripNothingOpenWithV4();
    mvSameBlockRegistration(e);
    require(data.length == 0, "UNSAFE: no callback data");
}

// The start before the trades: no trade has touched the core yet, so the desk has recorded no street price.
function setupMvSaleBeforeThePriceLift(env e, bytes32 id, bytes data) {
    mvLiftSharedStart(e, id, data);
    DataTypes.OtcSnapshot w = _MetaVifi.otcSnapshot(e, id);
    require(w.blockLow == 0 && w.sBlock == 0 && w.mark == 0 && w.markTime == 0,
        "SCOPE: the desk's record still empty, as the registration leaves it");
    mvRealVpammAtGenesis();
    mvLiftBooks(e, 66450000000000000000000000, 50000000000000000000000, 100000000000, 0, 49999999999999999978180,
        MV_LIFT_PARKED_FIAT(), 3322499999999999999999996, 3999375862906300692800477);
}

// The start a day after them: a purchase of 1,000 USDC, the sale of all the caller's fiat, a purchase with the rest.
function setupMvSaleAfterThePriceLift(env e, bytes32 id, bytes data) {
    mvLiftSharedStart(e, id, data);
    DataTypes.OtcSnapshot w = _MetaVifi.otcSnapshot(e, id);
    require(e.block.number >= 43200 && to_mathint(w.blockLow) == (e.block.number - 43200) % 2^32
        && to_mathint(w.sBlock) == 1395449999999999999999,
        "SCOPE: the desk's last record is the trades', a day of two-second blocks earlier, at the price before them");
    require(to_mathint(w.mark) == 1403750586583509675802 && to_mathint(w.markTime) == 1795132800,
        "SCOPE: the desk's highest street price, recorded at the last of the trades");
    mvRealVpammAt(646042257366923290150114497926, 41972, 407584347098855110096319);
    mvLiftBooks(e, 66429523263717000000000000, 49984592373000000000000, 99984592373, 15407627,
        49984592372999999978180, 49173000000798983919511526, 3323524152409316277930705, 3977874973415000495358246);
}

// The core's own exit of the whole sale, at the code's payout; the exit of another amount keeps a free answer.
function mvLiftExitCVL(uint256 fiat) returns uint256 {
    uint256 paid;
    require(to_mathint(fiat) == MV_LIFT_SALE() => to_mathint(paid) == MV_LIFT_USDC_FROM_EXIT(),
        "UNSAFE: the exit of 1,000,000 fiat tokens answers the code's payout and takes no fiat");
    return paid;
}

// v4's answer to the exit's purchase of 716.097752 redemption tokens on the pool the trades leave.
function mvLiftPoolAnswersTheBuyback() {
    address pm = _MetaVifi.poolManager();
    bytes32 pid = mvTripPoolId();
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 655432221719523378642065478312
        && ghostPoolManagerTick[pm][pid] == 42261
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319,
        "TRUSTED: v4 leaves the pool at its own price and tick after the purchase, the liquidity unchanged");
    require(ghostERC20Balances128[ghostMvOneCurrencyFt][pm] == MV_LIFT_MANAGER_FIAT_AFTER_EXIT(),
        "TRUSTED: v4 charges the fiat tokens its curve asks for the purchase");
}
