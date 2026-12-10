import "../currency/MetaVifi_full_point.spec";
import "../currency/MetaVifi_single_point_expansion.spec";
import "../currency/MetaVifi_single_point_state.spec";

// The answers the full point leaves free to a contraction of one FT exact in, required after the call at the values
// v4 and the deployment give there; no fault on the core's books moves any of them.
function mvContractionAnswersAtTheFullPoint(env e, address recipient, mathint ftCharged, mathint rtBought,
    mathint priceAfter, mathint tickAfter) {
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SCOPE: the TickMath summary's prices at the full range's two ticks, v4's own");
    require(ghostPoolManagerUnlocked[pm] && ghostPoolManagerLpFee24[pm][pid] == 0,
        "SCOPE: the PoolManager's lock open, as the door requires, and the pool's fee its key's zero");
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == priceAfter && ghostPoolManagerTick[pm][pid] == tickAfter
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110093601,
        "UNSAFE: the pool after the swap at v4's price and tick, its liquidity the core's full-range position's");
    require(ghostERC20Balances128[ft][pm] == 3322500000000000000000000 + ftCharged
        && ghostERC20Balances128[rt][pm] == 50000000000000000000000 - rtBought,
        "UNSAFE: the swap's two legs at v4's, the PoolManager holding them");
    require(ghostVARQCallbackLastPaid256 == 1000000000000000000 && ghostERC20Balances128[ft][e.msg.sender] == 0
        && ghostERC20Balances128[ft][_MetaVifi] == ghostMvOneCurrencyZF256
        && ghostERC20Balances128[rt][_MetaVifi] == ghostMvOneCurrencyZR256,
        "SCOPE: the payer pays the one FT it holds, exactly, and gifts the core neither leg");
    require(ghostERC20Balances128[usdc][recipient] + ghostERC20Balances128[usdc][_MetaVifi] == 100000000000,
        "SCOPE: a recipient that held no USDC, and no USDC gifted to the core");
    require(ghostMvOneCurrencySsammKeyCurrency0 == ft
        && ghostSsCvlReserve0128[ssHook] == 13290000000000000000000000 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 13290000000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 26580000000000000000000000,
        "UNSAFE: the ssAMM at the Issuer's genesis seed, the FT sorted first: W_F and its cNGN leg at par");
    env eG;
    uint256 seedD = readDSsAMMMathCVL(13290000000000000000000000, 13290000000000000000000000,
        require_uint256(ghostSsCvlAmplification256[ssHook]));
    require(ghostMvOneThetaMinOf256 == 100000000000000000
        && _MetaVifi.genesisDOf(eG, ghostMvCurrencyIdOne) == seedD,
        "UNSAFE: the naira's theta floor of 0.1 over the seed's D");
}
