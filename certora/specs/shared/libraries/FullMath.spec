// Uniswap v4 FullMath: mulDiv answered by the exact floor it returns; LiquidityAmounts stays real.

import "../math.spec";

methods {
    // SAFE: the floor of a times b over the denominator, over the full product; it reverts as the library's require
    function FullMath.mulDiv(uint256 a, uint256 b, uint256 denominator) internal returns (uint256)
        => mulDivDownCVL(a, b, denominator);
}
