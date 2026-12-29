// The two examples with their figures filled in: addresses, balances, each division's quotient, v4's one swap.

import "MetaVifi_LinkedssAMMHook_contraction_example_definitions.spec";

// 2^96, v4's fixed point unit, the pool's price and its liquidity, as the start sets them.
definition MS_LIGHT_Q96() returns mathint = 79228162514264337593543950336;
definition MS_LIGHT_SQRT_PRICE() returns mathint = 645843177804368339026270910302;
definition MS_LIGHT_LIQUIDITY() returns mathint = 407584347098855110096319;

// The code asks for a times b over c, and q is its floor.
definition msLightFloor(mathint n, mathint m, mathint d, bool up, mathint a, mathint b, mathint c, mathint q)
    returns bool = !up && n == a && m == b && d == c && q * c <= a * b && (q + 1) * c > a * b;

// The code asks for a times b over c rounded up, and q is its ceiling.
definition msLightCeiling(mathint n, mathint m, mathint d, bool up, mathint a, mathint b, mathint c, mathint q)
    returns bool = up && n == a && m == b && d == c && q * c >= a * b && (q - 1) * c < a * b;

// The divisions that need no figure: a zero factor, or a factor equal to the divisor.
definition msLightPlainQuotient(mathint n, mathint m, mathint d) returns mathint =
    d <= 0 ? -1 : (n == 0 || m == 0 ? 0 : (m == d ? n : (n == d ? m : -1)));

// The pool's price, the protocol rate and the pool's two curve reserves.
definition msLightPoolQuotient(mathint n, mathint m, mathint d, bool up) returns mathint =
    msLightFloor(n, m, d, up, MS_LIGHT_SQRT_PRICE(), MS_LIGHT_SQRT_PRICE(), MS_LIGHT_Q96(),
        5264711399072865233090995499826) ? 5264711399072865233090995499826
    : (msLightFloor(n, m, d, up, 5264711399072865233090995499826, 10^18, MS_LIGHT_Q96(),
        66449999999999999999) ? 66449999999999999999
    : (msLightFloor(n, m, d, up, 66450000 * 10^18, 10^18, 50000 * 10^18, 1329 * 10^18) ? 1329 * 10^18
    : (msLightFloor(n, m, d, up, MS_LIGHT_LIQUIDITY(), MS_LIGHT_Q96(), MS_LIGHT_SQRT_PRICE(),
        50000000000000000000333) ? 50000000000000000000333
    : (msLightFloor(n, m, d, up, MS_LIGHT_LIQUIDITY(), MS_LIGHT_SQRT_PRICE(), MS_LIGHT_Q96(),
        3322500000000000000022149) ? 3322500000000000000022149
    : -1))));

// The sale's fiat tokens burned and its fee, then the purchase's fee and the fiat tokens it mints.
definition msLightCallQuotient(mathint n, mathint m, mathint d, bool up) returns mathint =
    msLightFloor(n, m, d, up, 716 * 10^12, 1329 * 10^18, 10^18, 951564 * 10^12) ? 951564 * 10^12
    : (msLightCeiling(n, m, d, up, 716, 2 * 10^15, 10^18, 2) ? 2
    : (msLightCeiling(n, m, d, up, 1000 * 10^6, 2 * 10^15, 10^18, 2 * 10^6) ? 2 * 10^6
    : (msLightFloor(n, m, d, up, 998 * 10^18, 1329 * 10^18, 10^18, 1326342 * 10^18) ? 1326342 * 10^18
    : -1)));

// The exact quotient of one division of the two calls. A division of no entry ends the run.
function msLightQuotient(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    mathint plain = msLightPlainQuotient(numerator, multiplier, denominator);
    mathint pool = msLightPoolQuotient(numerator, multiplier, denominator, roundingUp);
    mathint inCall = msLightCallQuotient(numerator, multiplier, denominator, roundingUp);
    mathint known = plain >= 0 ? plain : (pool >= 0 ? pool : inCall);
    require(known >= 0 && known <= max_uint256,
        "SAFE: a run that divides other figures is no example; every entry is checked against its own product");
    return require_uint256(known);
}

// The stable pool's depth, read at the start's own two reserves; neither call moves them.
function msLightStablePoolDepth(uint256 x, uint256 y, uint256 a) returns uint256 {
    require(to_mathint(x) == MS_STABLE_POOL_FIAT() && to_mathint(y) == 17954500 * 10^18 && a == 1000,
        "SAFE: a run that reads the depth at other reserves is no example");
    return assert_uint256(27909000 * 10^18);
}

// Whether a token's five holders are the core, the PoolManager, the caller, the Issuer and the vault.
definition MS_LIGHT_HOLDERS(address token, address core, address pm, address caller, address issuer) returns bool =
    ghostErc20AccountsValues[token][0] == core && ghostErc20AccountsValues[token][1] == pm
    && ghostErc20AccountsValues[token][2] == caller && ghostErc20AccountsValues[token][3] == issuer
    && ghostErc20AccountsValues[token][4] == ghostMvVault;

// One address for each token, hook and account the start leaves free, in the order its two pool keys need.
// The vpAMM and VARQ hooks end in the flags the factory asks of them, 10408 and 10376.
function msLightAddresses(env e, address issuer) {
    require(ghostMvOneCurrencyRt == 20000000 && ghostMvOneCurrencyFt == 30000000
        && ghostMvOneCurrencyRwaFiat == 40000000 && _MetaVifi.usdc() == 50000000,
        "SCOPE: the four tokens at one address each");
    require(_MetaVifi.poolManager() == 60000000 && ghostMvOneCurrencyRateSource == 70000000
        && ghostMvOneCurrencyVpammKeyHooks == 16394408 && ghostMvOneCurrencyVarqKeyHooks == 32778376,
        "SCOPE: the PoolManager, the rate source and two hooks at one address each");
    require(ghostMvKeeper == 80000000 && ghostMvFactory == 90000000 && ghostMvVault == 100000000,
        "SCOPE: the keeper, the factory and the vault at one address each");
    require(e.msg.sender == 110000000 && issuer == 120000000 && e.block.number == 54043926,
        "SCOPE: the caller and the Issuer at one address each, and one block number");
}

// Who holds the three tokens the calls move, and that nobody else does.
function msLightHolders(env e, address issuer, mathint callerUsdc) {
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(MS_LIGHT_HOLDERS(ft, _MetaVifi, pm, e.msg.sender, issuer)
        && MS_LIGHT_HOLDERS(rt, _MetaVifi, pm, e.msg.sender, issuer)
        && MS_LIGHT_HOLDERS(usdc, _MetaVifi, pm, e.msg.sender, issuer),
        "SCOPE: the holders of the three tokens the calls move, in one order");
    require(ghostERC20Balances128[ft][issuer] == 0 && ghostERC20Balances128[ft][ghostMvVault] == 0
        && ghostERC20Balances128[rt][e.msg.sender] == 0 && ghostERC20Balances128[rt][issuer] == 0
        && ghostERC20Balances128[rt][ghostMvVault] == 0,
        "SCOPE: the start's other holders of the two legs hold none, as its supplies leave them");
    require(ghostERC20Balances128[usdc][e.msg.sender] == callerUsdc && ghostERC20Balances128[usdc][pm] == 0
        && ghostERC20Balances128[usdc][issuer] == 0 && ghostERC20Balances128[usdc][ghostMvVault] == 0
        && ghostERC20TotalSupply256[usdc] == 1010000 * 10^6 + callerUsdc,
        "SCOPE: no USDC but the core's and what the caller spends");
}

// v4's answer to the call's one swap, given at the swap; the shared model leaves it free inside v4's limits.
function msLightSwap(address pm, address caller, PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bool sellsRt,
    mathint specified, mathint rtDelta, mathint ftDelta, mathint priceAfter, mathint tickAfter)
    returns BalanceDeltaLibrary.BalanceDelta
{
    require(pm == _MetaVifi.poolManager() && caller == _MetaVifi && key.currency0 == ghostMvOneCurrencyRt
        && key.currency1 == ghostMvOneCurrencyFt && key.fee == 0 && key.tickSpacing == 60
        && key.hooks == ghostMvOneCurrencyVpammKeyHooks,
        "SAFE: a run that swaps in another pool is no example");
    require(params.zeroForOne == sellsRt && to_mathint(params.amountSpecified) == specified
        && ghostPoolManagerSqrtPriceX96[pm][msExamplePoolId()] == MS_LIGHT_SQRT_PRICE(),
        "SAFE: a run that swaps another amount or at another price is no example");
    require(sellsRt ? to_mathint(params.sqrtPriceLimitX96) <= priceAfter
            && to_mathint(params.sqrtPriceLimitX96) > PM_MIN_SQRT_PRICE()
        : to_mathint(params.sqrtPriceLimitX96) >= priceAfter
            && to_mathint(params.sqrtPriceLimitX96) < PM_MAX_SQRT_PRICE(),
        "ASSERT: the swap ends inside its price limit, itself inside v4's bounds");
    bytes32 pid = msExamplePoolId();
    ghostPoolManagerSqrtPriceX96[pm][pid] = priceAfter;
    ghostPoolManagerTick[pm][pid] = tickAfter;
    ghostPoolManagerLiquidity128[pm][pid] = MS_LIGHT_LIQUIDITY();
    // the hook's ledger moves by both legs, RT as currency0; the figure must be its constant product quote
    address hookAt = key.hooks;
    mathint rtReserve = ghostVpammReserve0128[hookAt][pid];
    mathint ftReserve = ghostVpammReserve1128[hookAt][pid];
    require(sellsRt
            ? ftDelta * (rtReserve - rtDelta) <= ftReserve * (0 - rtDelta)
                && (ftDelta + 1) * (rtReserve - rtDelta) > ftReserve * (0 - rtDelta)
            : (0 - ftDelta) * (rtReserve - rtDelta) >= ftReserve * rtDelta
                && (0 - ftDelta - 1) * (rtReserve - rtDelta) < ftReserve * rtDelta,
        "SAFE: a run whose swap figure is not the hook's quote is no example");
    ghostVpammReserve0128[hookAt][pid] = rtReserve - rtDelta;
    ghostVpammReserve1128[hookAt][pid] = ftReserve - ftDelta;
    accountDeltaPoolManagerCVL(pm, caller, key.currency0, rtDelta);
    accountDeltaPoolManagerCVL(pm, caller, key.currency1, ftDelta);
    BalanceDeltaLibrary.BalanceDelta delta;
    require(to_mathint(delta) == DELTA_WORD_BITOPS(rtDelta, ftDelta), "SAFE: binds the v4 packing of the legs");
    return delta;
}

// The caller asked for its payment: it sends what it owes and nothing else.
function msLightPayment(address payer, address core, bytes32 id, address token, uint256 owed, address owedToken,
    mathint owedAmount)
{
    require(payer != core && core == _MetaVifi && token == owedToken && to_mathint(owed) == owedAmount,
        "SAFE: a run that asks for another payment is no example");
    ghostVARQCallbackCalls = ghostVARQCallbackCalls + 1;
    ghostVARQCallbackLastPayer = payer;
    ghostVARQCallbackLastId = id;
    ghostVARQCallbackLastToken = token;
    ghostVARQCallbackLastOwed256 = owed;
    ghostVARQCallbackLastPaid256 = owed;
    require(transferERC20CVL(token, payer, core, owed), "ASSERT: the payer's transfer succeeds");
}
