// The expansion NAV point's books, for the expansion NAV point spec, which imports it with the registration point.

// The vpAMM's price after the point's expansion sells its one redemption token: v4's own next price from an amount0
// input (SqrtPriceMath.getNextSqrtPriceFromAmount0RoundingUp) at the point's price and the core's full-range liquidity.
definition SQRT_PRICE_AFTER_ONE_RT_SOLD() returns mathint = 645830261199144356139148127312;

// The full point's books on the registration point, with the oracle rate fresh at the protocol rate of 1329.
function mvExpansionNavPointPinTheBooks(env e) {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostMvOneCurrencyHU256 == 0 && ghostMvOneCurrencyZF256 == 0 && ghostMvOneCurrencyZR256 == 0,
        "UNSAFE: no hub and nothing parked, the hub moved into escrow");
    require(ghostERC20Balances128[ft][_MetaVifi] == 0 && ghostERC20Balances128[rt][_MetaVifi] == 0,
        "UNSAFE: the core holds neither leg, nothing being parked");
    require(ghostERC20Balances128[rt][pm] == 50000000000000000000000
        && ghostERC20Balances128[ft][pm] == 3322500000000000000000000,
        "UNSAFE: the PoolManager holds the core's position's two legs");
    require(MV_HELD_ONLY_BY(rt, _MetaVifi, pm), "UNSAFE: no holder of RT but the core and the PoolManager");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 100000000000,
        "UNSAFE: the core's idle USDC is its currency's escrow");
    require(ghostMvAResU256 == 0 && ghostMvAU256 == 0 && ghostMvTU256 == 0,
        "UNSAFE: no vault float, reservation or purse yet");
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvOnePausedUntilOf256 == 0,
        "UNSAFE: no pause ever set");
    require(ghostOgCvlRate256[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 1329000000000000000000
        && ghostOgCvlAcceptedAt64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] + 1 == e.block.timestamp
        && ghostOgCvlTauStale64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 259200,
        "UNSAFE: a fresh oracle rate at the protocol rate of 1329");
}
