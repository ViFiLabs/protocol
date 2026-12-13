// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @notice The surface of FullRangeV4Reference that a 0.8.30 test calls. The reference itself compiles under
/// 0.8.26 because it names the concrete PoolManager, which a 0.8.30 file cannot import
/// @dev Test-only. Every figure is in the token's own units, 18 decimals in the suites that use it
interface IFullRangeV4Reference {
    /// @notice The pool's currency0 token
    function token0() external view returns (address);

    /// @notice The pool's currency1 token
    function token1() external view returns (address);

    /// @notice Opens the full-range position, once, at the price the reference was built with
    /// @param offer0 The most currency0 the position may take
    /// @param offer1 The most currency1 the position may take
    /// @return liq The liquidity minted
    /// @return paid0 The currency0 the pool charged
    /// @return paid1 The currency1 the pool charged
    function seed(uint256 offer0, uint256 offer1) external returns (uint128 liq, uint256 paid0, uint256 paid1);

    /// @notice What an exact-input swap would return, without changing the pool
    function quoteExactIn(bool zeroForOne, uint256 amountIn) external returns (uint256 amountOut);

    /// @notice What an exact-output swap would charge, without changing the pool
    function quoteExactOut(bool zeroForOne, uint256 amountOut) external returns (uint256 amountIn);

    /// @notice Runs an exact-input swap and keeps its effect on the pool
    function swapExactIn(bool zeroForOne, uint256 amountIn) external returns (uint256 amountOut);

    /// @notice Runs an exact-output swap and keeps its effect on the pool
    function swapExactOut(bool zeroForOne, uint256 amountOut) external returns (uint256 amountIn);

    /// @notice The pool's current sqrt price, Q96
    function sqrtPriceX96() external view returns (uint160);

    /// @notice The pool's in-range liquidity
    function liquidity() external view returns (uint128);

    /// @notice The reserves v4 prices a swap on, floored: currency0 then currency1
    /// @dev Liquidity over the sqrt price for currency0, liquidity times the sqrt price for currency1. They sit
    /// above the position's real amounts, which the full-range bounds trim
    function virtualReserves() external view returns (uint256 x0, uint256 y1);
}
