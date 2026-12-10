// The contract alias, methods entries and helper functions of the MetaVifi depth slice properties spec,
// which imports this file.

using AirlockLibDepthHarness as _AirlockDepth;

methods {
    function _AirlockDepth.removeDepth(bytes32, uint256) external returns (uint256, uint256);
    function _AirlockDepth.residualDepth(bytes32) external returns (uint256) envfree;
    function _AirlockDepth.poolReserves(bytes32) external returns (uint256, uint256) envfree;
    function _AirlockDepth.fiatTokenOf(bytes32) external returns (address) envfree;
    function _AirlockDepth.redemptionTokenOf(bytes32) external returns (address) envfree;
    function _AirlockDepth.parkedFiatOf(bytes32) external returns (uint256) envfree;
    function _AirlockDepth.parkedRedemptionOf(bytes32) external returns (uint256) envfree;
    function _AirlockDepth.positionRedemptionOf(bytes32) external returns (uint256) envfree;
    function _AirlockDepth.isTerminated(bytes32) external returns (bool) envfree;
}

// The protocol rate a removal exercises at, zero on an empty redemption supply.
function mvDepthRate(bytes32 id) returns uint256 {
    address fiatToken = _AirlockDepth.fiatTokenOf(id);
    address redemptionToken = _AirlockDepth.redemptionTokenOf(id);
    uint256 fiatSupply = require_uint256(ghostERC20TotalSupply256[fiatToken]);
    uint256 redemptionSupply = require_uint256(ghostERC20TotalSupply256[redemptionToken]);
    if (redemptionSupply == 0) {
        return 0;
    }
    return mulDivDownCVL(fiatSupply, require_uint256(WAD_EXITMATH()), redemptionSupply);
}

// The part of a removal the parked books cannot exercise, asked of the pool.
function mvDepthPoolPart(bytes32 id, uint256 rOut) returns mathint {
    uint256 rate = mvDepthRate(id);
    uint256 parkedFiat = _AirlockDepth.parkedFiatOf(id);
    uint256 parkedRedemption = _AirlockDepth.parkedRedemptionOf(id);
    mathint fiatCover = 0;
    if (rate != 0) {
        fiatCover = mulDivDownCVL(parkedFiat, require_uint256(WAD_EXITMATH()), rate);
    }
    mathint cover = minMathint(parkedRedemption, fiatCover);
    return maxMathint(rOut - cover, 0);
}

// What an exit of all circulating fiat buys from the pool, per ExitMath.
function mvDepthWholeExit(bytes32 id, uint256 poolRedemption, uint256 poolFiat) returns mathint {
    bool terminated = _AirlockDepth.isTerminated(id);
    if (terminated) {
        return 0;
    }
    address fiatToken = _AirlockDepth.fiatTokenOf(id);
    uint256 parkedFiat = _AirlockDepth.parkedFiatOf(id);
    mathint circulating = ghostERC20TotalSupply256[fiatToken] - poolFiat - parkedFiat;
    if (circulating <= 0) {
        return 0;
    }
    uint256 rate = mvDepthRate(id);
    return ghostOptimalR(require_uint256(circulating), poolRedemption, poolFiat, rate);
}
