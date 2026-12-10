// Spark PSM3 as SusdsAdapter calls it, priced at one conversion rate per block with PSM3._getSwapQuote's rounding:
// the solo layer of the sUSDS rate confs only, in place of the shared free-quote model.

import "../tokens/erc20.spec";

// SCOPE: one PSM3 answers every call, the adapter's constant Addresses.PSM3; nothing is keyed by the PSM
methods {
    // ASSERT: the gate is the PSM's own (PSM3.swapExactIn); the pull and the push revert on a short payer
    // SAFE: the quote prices the USDC and sUSDS pair the one caller passes; any other pair refuses, as PSM3 does
    function _.swapExactIn(
        address assetIn,
        address assetOut,
        uint256 amountIn,
        uint256 minAmountOut,
        address receiver,
        uint256 referralCode
    ) external with (env e)
        => swapExactInPSM3RateCVL(e, calledContract, assetIn, assetOut, amountIn, minAmountOut, receiver)
        expect uint256 UNRESOLVED;

    // ASSERT: the gate is the PSM's own (PSM3.swapExactOut); the pull and the push revert on a short payer
    // SAFE: the quote prices the sUSDS and USDC pair the one caller passes; any other pair refuses, as PSM3 does
    function _.swapExactOut(
        address assetIn,
        address assetOut,
        uint256 amountOut,
        uint256 maxAmountIn,
        address receiver,
        uint256 referralCode
    ) external with (env e)
        => swapExactOutPSM3RateCVL(e, calledContract, assetIn, assetOut, amountOut, maxAmountIn, receiver)
        expect uint256 UNRESOLVED;

    // SAFE: the preview PSM3 computes, rounded down, from the rate the swaps read at the same block
    function _.previewSwapExactIn(address assetIn, address assetOut, uint256 amountIn) external with (env e)
        => previewSwapExactInPSM3RateCVL(e, assetIn, assetOut, amountIn) expect uint256 UNRESOLVED;

    // SAFE: a getter of a storage address; it never reverts.
    function _.pocket() external => ghostPSM3RatePocket expect address UNRESOLVED;

    // SAFE: a getter of an immutable; it never reverts.
    function _.rateProvider() external => ghostPSM3RateProvider expect address UNRESOLVED;
}

// PSM3's USDC and sUSDS, the pair the one caller swaps; bound by the setup to the adapter's constants.
persistent ghost address ghostPSM3RateUsdc;

persistent ghost address ghostPSM3RateSusds;

// Where PSM3 keeps its USDC; the PSM itself or another account the owner names.
persistent ghost address ghostPSM3RatePocket;

// The provider PSM3 reads its conversion rate from.
persistent ghost address ghostPSM3RateProvider;

// The provider's sUSDS conversion rate at a block time, in RAY units, one rate per block, read alike by every swap
// and preview in it; a later block may carry another.
persistent ghost mapping(uint256 => uint256) ghostPSM3RateAt {
    // TRUSTED: Sky's sUSDS conversion rate starts at par and only accrues, so the provider never prices it below par
    axiom forall uint256 t. ghostPSM3RateAt[t] >= 10^27;
}

// The rate's unit, 1e27, the RAY PSM3 divides by (PSM3._convertToSUsds, _convertFromSUsds).
definition PSM3_RATE_RAY() returns mathint = 10^27;

// PSM3._getSwapQuote of amount of asset in quoteAsset at the block's rate: USDC to sUSDS by _convertToSUsds, sUSDS to
// USDC by _convertFromSUsds (USDC 6 dp, sUSDS 18 dp), down or up as asked; another pair or an overflow refuses.
function quotePSM3RateCVL(env e, address asset, address quoteAsset, uint256 amount, bool roundUp) returns uint256 {
    mathint rate = ghostPSM3RateAt[e.block.timestamp];
    bool toSusds = asset == ghostPSM3RateUsdc && quoteAsset == ghostPSM3RateSusds;
    bool fromSusds = asset == ghostPSM3RateSusds && quoteAsset == ghostPSM3RateUsdc;
    if (!toSusds && !fromSusds) {
        revert("PSM3/invalid-asset");
    }
    if (toSusds && amount * PSM3_RATE_RAY() > max_uint256) {
        revert("the conversion to sUSDS overflows");
    }
    if (!toSusds && amount * rate > max_uint256) {
        revert("the conversion from sUSDS overflows");
    }
    mathint quote = toSusds
        ? (roundUp ? ((amount * PSM3_RATE_RAY() + rate - 1) / rate) * 1000000000000
            : (amount * PSM3_RATE_RAY() / rate) * 1000000000000)
        : (roundUp ? ((amount * rate + PSM3_RATE_RAY() - 1) / PSM3_RATE_RAY() + 1000000000000 - 1) / 1000000000000
            : (amount * rate / PSM3_RATE_RAY()) / 1000000000000);
    if (quote > max_uint256) {
        revert("the quote overflows");
    }
    return require_uint256(quote);
}

// Where PSM3 holds an asset (PSM3._getAssetCustodian).
function custodianPSM3RateCVL(address psm, address asset) returns address {
    return asset == ghostPSM3RateUsdc ? ghostPSM3RatePocket : psm;
}

// A SafeERC20 transferFrom PSM3 runs as the spender: it reverts when the payer is short, else moves the ledger.
function pullPSM3RateCVL(address token, address psm, address from, address to, uint256 amount) {
    if (
        ghostERC20Balances128[token][from] < to_mathint(amount)
        || (ghostERC20Allowances256[token][from][psm] != max_uint256
            && ghostERC20Allowances256[token][from][psm] < to_mathint(amount))
    ) {
        revert("SafeERC20FailedOperation");
    }
    require(transferFromERC20CVL(token, psm, from, to, amount), "ASSERT: the token's transferFrom returns true");
}

// A SafeERC20 transfer out of PSM3's own balance: it reverts when the PSM is short, else moves the ledger.
function payPSM3RateCVL(address token, address psm, address to, uint256 amount) {
    if (ghostERC20Balances128[token][psm] < to_mathint(amount)) {
        revert("SafeERC20FailedOperation");
    }
    require(transferERC20CVL(token, psm, to, amount), "ASSERT: the token's transfer returns true");
}

// PSM3 pays an asset out: USDC from the pocket under the pocket's allowance unless the pocket is the PSM itself,
// every other asset from its own balance (PSM3._pushAsset).
function pushPSM3RateCVL(address psm, address asset, address receiver, uint256 amount) {
    if (asset == ghostPSM3RateUsdc && ghostPSM3RatePocket != psm) {
        pullPSM3RateCVL(asset, psm, ghostPSM3RatePocket, receiver, amount);
    } else {
        payPSM3RateCVL(asset, psm, receiver, amount);
    }
}

function previewSwapExactInPSM3RateCVL(env e, address assetIn, address assetOut, uint256 amountIn) returns uint256 {
    return quotePSM3RateCVL(e, assetIn, assetOut, amountIn, false);
}

// PSM3.swapExactIn: the quote rounded down, the min-out gate, the pull to the custodian and the push.
function swapExactInPSM3RateCVL(
    env e,
    address psm,
    address assetIn,
    address assetOut,
    uint256 amountIn,
    uint256 minAmountOut,
    address receiver
) returns uint256 {
    if (amountIn == 0 || receiver == 0) {
        revert("PSM3/invalid-amountIn or PSM3/invalid-receiver");
    }
    uint256 amountOut = quotePSM3RateCVL(e, assetIn, assetOut, amountIn, false);
    if (amountOut < minAmountOut) {
        revert("PSM3/amountOut-too-low");
    }
    pullPSM3RateCVL(assetIn, psm, e.msg.sender, custodianPSM3RateCVL(psm, assetIn), amountIn);
    pushPSM3RateCVL(psm, assetOut, receiver, amountOut);
    return amountOut;
}

// PSM3.swapExactOut: the input quoted the other way rounded up, the max-in gate, the pull and the push.
function swapExactOutPSM3RateCVL(
    env e,
    address psm,
    address assetIn,
    address assetOut,
    uint256 amountOut,
    uint256 maxAmountIn,
    address receiver
) returns uint256 {
    if (amountOut == 0 || receiver == 0) {
        revert("PSM3/invalid-amountOut or PSM3/invalid-receiver");
    }
    uint256 amountIn = quotePSM3RateCVL(e, assetOut, assetIn, amountOut, true);
    if (amountIn > maxAmountIn) {
        revert("PSM3/amountIn-too-high");
    }
    pullPSM3RateCVL(assetIn, psm, e.msg.sender, custodianPSM3RateCVL(psm, assetIn), amountIn);
    pushPSM3RateCVL(psm, assetOut, receiver, amountOut);
    return amountIn;
}

// Binds the PSM's two assets to the caller's constants and its two addresses to the deployment's.
function setupPSM3Rate(address usdc, address susds) {
    require(ghostPSM3RateUsdc == usdc,
        "TRUSTED: PSM3 on Base holds Base USDC, the constant the adapter is built over (Addresses.USDC, PSM3)");
    require(ghostPSM3RateSusds == susds,
        "TRUSTED: PSM3 on Base converts the sUSDS the adapter holds (Addresses.SUSDS, PSM3)");
    require(ghostPSM3RatePocket != 0, "SCOPE: PSM3 refuses a zero pocket (PSM3.setPocket) and starts with itself");
    require(ghostPSM3RateProvider != 0, "SCOPE: PSM3 refuses a zero rate provider at construction");
}
