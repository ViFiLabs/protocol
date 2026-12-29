// A currency as its registration leaves it, and one 1,000 USDC purchase's effect on what a termination's rate reads.

import "../../../shared/math.spec";
import "../../../shared/libraries/FullMath.spec";
import "../../../shared/tokens/erc20.spec";

using AirlockLib as _LockRateAirlockLib;
using AycLib as _LockRateAycLib;
using GuarantorLib as _LockRateGuarantorLib;
using MintLib as _LockRateMintLib;
using OtcLib as _LockRateOtcLib;
using TerminationLib as _LockRateTerminationLib;
using VARQLib as _LockRateVARQLib;
using WaterfallLib as _LockRateWaterfallLib;

methods {
    function fiatToken() external returns (address) envfree;
    function redemptionToken() external returns (address) envfree;
    function ftIsCurrency0() external returns (bool) envfree;
    function vpammKeyOf() external returns (address, address, uint24, int24, address) envfree;
    function lockRateAt(uint160) external returns (uint256) envfree;
    function priceAfterSale(uint160, uint128, uint256) external returns (uint160) envfree;

    // SAFE: the ceiling of a times b over the denominator, over the full product; it reverts as the library's require
    function FullMath.mulDivRoundingUp(uint256 a, uint256 b, uint256 denominator) internal returns (uint256)
        => mulDivUpCVL(a, b, denominator);
}

// The vpAMM as a registration on the client's own NGN settings opens it: its price at the premium, its liquidity.
definition LOCK_RATE_SQRT_PRICE_MV_CVL() returns uint160 = 645843177804368339026270910302;
definition LOCK_RATE_LIQUIDITY_MV_CVL() returns uint128 = 407584347098855110096319;

// What 1,000 USDC buys at the genesis rate of 1329, after the 0.2% fee, in raw units of each token.
definition LOCK_RATE_BOUGHT_RT_MV_CVL() returns uint256 = 998000000000000000000;
definition LOCK_RATE_BOUGHT_FT_MV_CVL() returns uint256 = 1326342000000000000000000;

// The flags v4 reads from the low fourteen bits of the vpAMM hook's address, the ones ViFiFactory demands.
definition LOCK_RATE_HOOK_FLAGS_MV_CVL() returns mathint = 10408;

// The core's eight external libraries.
definition LOCK_RATE_CORE_LIBRARY_MV_CVL(address a) returns bool =
    a == _LockRateAirlockLib || a == _LockRateAycLib || a == _LockRateGuarantorLib || a == _LockRateMintLib
    || a == _LockRateOtcLib || a == _LockRateTerminationLib || a == _LockRateVARQLib || a == _LockRateWaterfallLib;

// An address a token or a hook of the core can have: no precompile, not this contract and none of the libraries.
definition LOCK_RATE_PLAIN_ADDRESS_MV_CVL(address a) returns bool =
    to_mathint(a) > 65535 && a != currentContract && !LOCK_RATE_CORE_LIBRARY_MV_CVL(a);

// The vpAMM pool's key as the factory writes it at the registration, its hook a contract of its own.
function mvLockRatePoolKey() {
    address ft = fiatToken();
    address rt = redemptionToken();
    address currency0;
    address currency1;
    uint24 fee;
    int24 tickSpacing;
    address hookAt;
    currency0, currency1, fee, tickSpacing, hookAt = vpammKeyOf();
    require(currency0 == rt && currency1 == ft && to_mathint(rt) < to_mathint(ft),
        "SCOPE: the pool's two tokens in v4's order, the redemption token's address the lower one");
    // (config: config/ngn.config.toml currency.vpamm.fee, currency.vpamm.tick_spacing)
    require(fee == 0 && tickSpacing == 60, "SCOPE: the vpAMM's fee and tick spacing at the config's values");
    require(to_mathint(hookAt) % 16384 == LOCK_RATE_HOOK_FLAGS_MV_CVL(),
        "SCOPE: the vpAMM's hook at an address with the flags the factory demands");
    require(LOCK_RATE_PLAIN_ADDRESS_MV_CVL(ft) && LOCK_RATE_PLAIN_ADDRESS_MV_CVL(rt)
        && LOCK_RATE_PLAIN_ADDRESS_MV_CVL(hookAt) && hookAt != ft && hookAt != rt,
        "SCOPE: the tokens and the hook are contracts apart, no precompile and none of the core's libraries");
}

// The two supplies the registration mints, a ratio of 1329, and the pool's key.
function setupMvLockRatePurchasePoint() {
    address ft = fiatToken();
    address rt = redemptionToken();
    require(ft != 0 && rt != 0 && ft != rt && ft != currentContract && rt != currentContract,
        "TRUSTED: ViFiFactory makes both legs fresh and apart");
    require(!ftIsCurrency0(), "SCOPE: FT as currency1, one of the two orders the token addresses can give");
    require(ghostERC20TotalSupply256[ft] == 66450000000000000000000000
        && ghostERC20TotalSupply256[rt] == 50000000000000000000000,
        "UNSAFE: the supplies the client's genesis settings mint");
    mvLockRatePoolKey();
}

// One purchase: both tokens are minted, and the core sells the bought redemption tokens into the pool. Returns the
// pool's price after that sale.
function mvLockRatePurchase() returns uint160 {
    address ft = fiatToken();
    address rt = redemptionToken();
    ghostERC20TotalSupply256[ft] = ghostERC20TotalSupply256[ft] + LOCK_RATE_BOUGHT_FT_MV_CVL();
    ghostERC20TotalSupply256[rt] = ghostERC20TotalSupply256[rt] + LOCK_RATE_BOUGHT_RT_MV_CVL();
    return priceAfterSale(LOCK_RATE_SQRT_PRICE_MV_CVL(), LOCK_RATE_LIQUIDITY_MV_CVL(), LOCK_RATE_BOUGHT_RT_MV_CVL());
}
