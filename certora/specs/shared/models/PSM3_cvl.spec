// Spark PSM3 as SusdsAdapter calls it: two gated swaps on the shared ERC20 ledger and a free preview.

import "../tokens/erc20.spec";

// SCOPE: one PSM3 answers every call, the adapter's constant Addresses.PSM3; nothing is keyed by the PSM
methods {
    // ASSERT: the gate is the PSM's own (PSM3.swapExactIn); the pull and the push revert on a short payer
    // SAFE: the asset pair is not checked; the one caller passes the USDC and sUSDS constants PSM3 quotes
    // TRUSTED: PSM3's own min-out gate gives INV-A06's receive side by construction; the adapter's bound is checked
    function _.swapExactIn(
        address assetIn,
        address assetOut,
        uint256 amountIn,
        uint256 minAmountOut,
        address receiver,
        uint256 referralCode
    ) external with (env e)
        => swapExactInPSM3CVL(e, calledContract, assetIn, assetOut, amountIn, minAmountOut, receiver)
        expect uint256 UNRESOLVED;

    // ASSERT: the gate is the PSM's own (PSM3.swapExactOut); the pull and the push revert on a short payer
    // SAFE: the asset pair is not checked; the one caller passes the sUSDS and USDC constants PSM3 quotes
    // TRUSTED: PSM3's own max-in gate gives INV-A06's spend side by construction; the adapter's bound is checked
    function _.swapExactOut(
        address assetIn,
        address assetOut,
        uint256 amountOut,
        uint256 maxAmountIn,
        address receiver,
        uint256 referralCode
    ) external with (env e)
        => swapExactOutPSM3CVL(e, calledContract, assetIn, assetOut, amountOut, maxAmountIn, receiver)
        expect uint256 UNRESOLVED;

    // SAFE: the preview reverts only on an unquoted pair; the one caller passes the quoted sUSDS and USDC constants
    function _.previewSwapExactIn(address assetIn, address assetOut, uint256 amountIn) external with (env e)
        => previewSwapExactInPSM3CVL(e, assetIn, assetOut, amountIn) expect uint256 UNRESOLVED;

    // SAFE: a getter of a storage address; it never reverts.
    function _.pocket() external => ghostPSM3Pocket expect address UNRESOLVED;

    // SAFE: a getter of an immutable; it never reverts.
    function _.rateProvider() external => ghostPSM3RateProvider expect address UNRESOLVED;
}

// PSM3's USDC, the asset its pocket holds; bound by the setup to the adapter's USDC.
persistent ghost address ghostPSM3Usdc;

// Where PSM3 keeps its USDC; the PSM itself or another account the owner names.
persistent ghost address ghostPSM3Pocket;

// The provider PSM3 reads the sUSDS conversion rate from.
persistent ghost address ghostPSM3RateProvider;

// What PSM3 quotes for amountIn of assetIn at a block time: the exact in preview, which the exact in swap pays.
// Free, read consistent within one block time; the rate moves with time, so a later block may quote anew.
persistent ghost mapping(address => mapping(address => mapping(uint256 => mapping(uint256 => uint256))))
    ghostPSM3QuoteExactIn;

// What PSM3 charges in assetIn for amountOut of assetOut at a block time: the exact out quote. Free, read
// consistent within one block time.
persistent ghost mapping(address => mapping(address => mapping(uint256 => mapping(uint256 => uint256))))
    ghostPSM3QuoteExactOut;

// What the swaps were asked and paid: the count, and the latest bound, amount and receiver of each kind.
persistent ghost mathint ghostPSM3SwapCalls {
    init_state axiom ghostPSM3SwapCalls == 0;
    // SAFE: a count of calls is never negative
    axiom ghostPSM3SwapCalls >= 0;
}

persistent ghost uint256 ghostPSM3LastMinAmountOut;

persistent ghost uint256 ghostPSM3LastAmountOut;

persistent ghost uint256 ghostPSM3LastMaxAmountIn;

persistent ghost uint256 ghostPSM3LastAmountIn;

persistent ghost address ghostPSM3LastReceiver;

// Where PSM3 holds an asset (PSM3._getAssetCustodian).
function custodianPSM3CVL(address psm, address asset) returns address {
    return asset == ghostPSM3Usdc ? ghostPSM3Pocket : psm;
}

// A SafeERC20 transferFrom PSM3 runs as the spender: it reverts when the payer is short, else moves the ledger.
function pullPSM3CVL(address token, address psm, address from, address to, uint256 amount) {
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
function payPSM3CVL(address token, address psm, address to, uint256 amount) {
    if (ghostERC20Balances128[token][psm] < to_mathint(amount)) {
        revert("SafeERC20FailedOperation");
    }
    require(transferERC20CVL(token, psm, to, amount), "ASSERT: the token's transfer returns true");
}

// PSM3 pays an asset out: USDC from the pocket under the pocket's allowance unless the pocket is the PSM itself,
// every other asset from its own balance (PSM3._pushAsset).
function pushPSM3CVL(address psm, address asset, address receiver, uint256 amount) {
    if (asset == ghostPSM3Usdc && ghostPSM3Pocket != psm) {
        pullPSM3CVL(asset, psm, ghostPSM3Pocket, receiver, amount);
    } else {
        payPSM3CVL(asset, psm, receiver, amount);
    }
}

function previewSwapExactInPSM3CVL(env e, address assetIn, address assetOut, uint256 amountIn) returns uint256 {
    return ghostPSM3QuoteExactIn[assetIn][assetOut][amountIn][e.block.timestamp];
}

function swapExactInPSM3CVL(
    env e,
    address psm,
    address assetIn,
    address assetOut,
    uint256 amountIn,
    uint256 minAmountOut,
    address receiver
) returns uint256 {
    uint256 amountOut = ghostPSM3QuoteExactIn[assetIn][assetOut][amountIn][e.block.timestamp];
    if (amountIn == 0 || receiver == 0 || amountOut < minAmountOut) {
        revert("PSM3/invalid-amountIn, PSM3/invalid-receiver or PSM3/amountOut-too-low");
    }
    ghostPSM3SwapCalls = ghostPSM3SwapCalls + 1;
    ghostPSM3LastMinAmountOut = minAmountOut;
    ghostPSM3LastAmountOut = amountOut;
    ghostPSM3LastReceiver = receiver;
    pullPSM3CVL(assetIn, psm, e.msg.sender, custodianPSM3CVL(psm, assetIn), amountIn);
    pushPSM3CVL(psm, assetOut, receiver, amountOut);
    return amountOut;
}

function swapExactOutPSM3CVL(
    env e,
    address psm,
    address assetIn,
    address assetOut,
    uint256 amountOut,
    uint256 maxAmountIn,
    address receiver
) returns uint256 {
    uint256 amountIn = ghostPSM3QuoteExactOut[assetIn][assetOut][amountOut][e.block.timestamp];
    if (amountOut == 0 || receiver == 0 || amountIn > maxAmountIn) {
        revert("PSM3/invalid-amountOut, PSM3/invalid-receiver or PSM3/amountIn-too-high");
    }
    ghostPSM3SwapCalls = ghostPSM3SwapCalls + 1;
    ghostPSM3LastMaxAmountIn = maxAmountIn;
    ghostPSM3LastAmountIn = amountIn;
    ghostPSM3LastReceiver = receiver;
    pullPSM3CVL(assetIn, psm, e.msg.sender, custodianPSM3CVL(psm, assetIn), amountIn);
    pushPSM3CVL(psm, assetOut, receiver, amountOut);
    return amountIn;
}

// Binds the PSM's USDC to the caller's and its two addresses to the deployment's.
function setupPSM3(address usdc) {
    require(ghostPSM3Usdc == usdc,
        "TRUSTED: PSM3 on Base holds Base USDC, the constant the adapter is built over (Addresses.USDC, PSM3)");
    require(ghostPSM3Pocket != 0, "SCOPE: PSM3 refuses a zero pocket (PSM3.setPocket) and starts with itself");
    require(ghostPSM3RateProvider != 0, "SCOPE: PSM3 refuses a zero rate provider at construction");
}
