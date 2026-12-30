// NGN with its desk open, a block after a holder has sold all its fiat tokens, and that holder with the USDC it got.

import "MetaVifi_same_block_desk_fill_cuts.spec";

// The USDC the sale paid, 7,968.031999 USDC in 6 decimals: the caller spends all of it.
definition MV_NEXT_BLOCK_USDC_IN() returns mathint = 7968031999;

// The USDC a whole fill books in the hub, the fee of 0.2% taken off.
definition MV_NEXT_BLOCK_HUB_AFTER_FILL() returns mathint = 7952095935;

// The fiat tokens the caller sold a block earlier, about 11,068,221.51: what 8,000 USDC had bought two days before.
definition MV_NEXT_BLOCK_FIAT_SOLD() returns mathint = 11068221513245033112583201;

// The fiat tokens the desk gives for the USDC of that sale, about 11,096,752.27.
definition MV_NEXT_BLOCK_FIAT_FROM_DESK() returns mathint = 11096752272474613329004770;

// The parked fiat tokens before the purchase.
definition MV_NEXT_BLOCK_PARKED_FIAT() returns mathint = 49173000001395449999998674;

// The PoolManager's tokens before the purchase, the vpAMM's two legs. The stable pool's fiat is in its hook's row.
definition MV_NEXT_BLOCK_MANAGER_REDEMPTION() returns mathint = 50000000000999999978180;
definition MV_NEXT_BLOCK_MANAGER_FIAT() returns mathint = 3322499999933550000001326;

// The desk's posted prices and floors, and its record of the sale's block: the street price the sale found.
function mvNextBlockDesk(env e, bytes32 id) {
    require(ghostMvOneOtcPremiumLimit128 == 1390000000000000000000 && ghostMvOneOtcPRev128 == 0
        && ghostMvOneOtcFloorZF128 == 500000000000000000 && ghostMvOneOtcFloorZR128 == 0,
        "SCOPE: the forward door posted at 1,390, the reverse one off, half the genesis parked fiat kept back");
    DataTypes.OtcSnapshot w = _MetaVifi.otcSnapshot(e, id);
    require(to_mathint(w.blockLow) == (e.block.number - 1) % 2^32 && to_mathint(w.sBlock) == 1378410431959764191629,
        "SCOPE: the desk's last record is the sale's, one block earlier, at the street price before it");
    require(to_mathint(w.mark) == 1395449999999999999999 && to_mathint(w.markTime) == 1795046400,
        "SCOPE: the desk's highest street price, recorded at the purchase two days earlier");
}

// The books after a registration (v4's rounding kept), an 8,000 USDC purchase and, two days later, its sale.
function mvNextBlockBooks() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostERC20TotalSupply256[ft] == 66450000001329000000000000
        && ghostERC20TotalSupply256[rt] == 50000000001000000000000,
        "SCOPE: the supplies those three steps leave, a supply ratio of 1329");
    require(ghostMvOneCurrencySU256 == 100000000001 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyQU256 == 31968000 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: the escrow and the two trades' fees of 31.968 USDC, no hub");
    require(ghostMvOneCurrencyXR256 == MV_NEXT_BLOCK_MANAGER_REDEMPTION()
        && ghostMvOneCurrencyZF256 == MV_NEXT_BLOCK_PARKED_FIAT() && ghostMvOneCurrencyZR256 == 21820,
        "SCOPE: pooled redemption and parked books after the sale, v4's registration rounding kept");
    require(ghostERC20Balances128[ft][_MetaVifi] == MV_NEXT_BLOCK_PARKED_FIAT()
        && ghostERC20Balances128[rt][_MetaVifi] == 21820,
        "SCOPE: the core holds the parked fiat and the parked redemption tokens, no more");
    require(ghostERC20Balances128[rt][pm] == MV_NEXT_BLOCK_MANAGER_REDEMPTION()
        && ghostERC20Balances128[ft][pm] == MV_NEXT_BLOCK_MANAGER_FIAT(),
        "SCOPE: the PoolManager holds the core's two vpAMM legs");
    require(MV_HELD_ONLY_BY(rt, _MetaVifi, pm),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
    require(ghostMvAU256 == 907500000000 && ghostMvTU256 == 2500000000 && ghostMvAResU256 == 0,
        "SCOPE: the vault float one deposit of 1,000,000 USDC and the registration leave, nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 1010031968001,
        "SCOPE: the core's idle USDC is the sum of its books");
}

// The vpAMM pool where the sale leaves it, and the stable pool at the Issuer's seed, which nobody has traded.
function mvNextBlockPools() {
    address pm = _MetaVifi.poolManager();
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    // (config: config/ngn.config.toml currency.vpamm.tick_spacing)
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 == 60 && !ghostMvOneCurrencyFtIsCurrency0,
        "UNSAFE: the vpAMM at the config's tick spacing, FT as currency1");
    bytes32 pid = mvTripPoolId();
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 645843177791451475470441880794
        && ghostPoolManagerTick[pm][pid] == 41966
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
        MV_NEXT_BLOCK_MANAGER_REDEMPTION(), MV_NEXT_BLOCK_MANAGER_FIAT());
}

// The whole start, and the seller of a block earlier with the USDC of its sale and no fiat tokens. The desk's running
// totals of earlier fills stay free here: each rule pins them (mvDeskNeverFilled).
function setupMvNextBlockPurchase(env e, bytes32 id, bytes data) {
    SETUP_MV(e, e);
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    mvSameBlockParameters(e, id);
    mvNextBlockDesk(e, id);
    mvNextBlockBooks();
    mvNextBlockPools();
    mvTripSurroundings(e);
    setupPoolManagerUnlocked(pm);
    mvTripNothingOpenWithV4();
    mvSameBlockRegistration(e);
    require(ghostERC20Balances128[usdc][e.msg.sender] == MV_NEXT_BLOCK_USDC_IN()
        && ghostERC20Balances128[ghostMvOneCurrencyFt][e.msg.sender] == 0,
        "SCOPE: the caller holds the USDC of its sale and no fiat tokens");
    require(data.length == 0, "UNSAFE: no callback data");
}
