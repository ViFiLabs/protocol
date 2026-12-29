// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { SwapMathCopy } from "./SwapMathCopy.sol";

// v4's one-step swap pricing, which the vpAMM pool runs as its own (the hook returns no delta), on the checked copies
// of SwapMath and SqrtPriceMath: the call forwards its arguments to the copy's body, and the contract holds no state.
contract SwapMathStepHarness {
    function computeSwapStep(
        uint160 sqrtPriceCurrentX96,
        uint160 sqrtPriceTargetX96,
        uint128 liquidity,
        int256 amountRemaining,
        uint24 feePips
    ) external pure returns (uint160, uint256, uint256, uint256) {
        return SwapMathCopy.computeSwapStep(
            sqrtPriceCurrentX96, sqrtPriceTargetX96, liquidity, amountRemaining, feePips
        );
    }
}
