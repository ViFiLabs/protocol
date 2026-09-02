// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Curve stableswap-ng pool. The pool is its own ERC-20 LP token (DESIGN.md D10),
/// so this interface carries both the AMM surface and the balanceOf/totalSupply reads
/// needed to treat the LP balance as S_G directly.
interface ICurvePool {
    function add_liquidity(uint256[] calldata amounts, uint256 minMintAmount) external returns (uint256);

    function get_virtual_price() external view returns (uint256);

    function balanceOf(address account) external view returns (uint256);

    function totalSupply() external view returns (uint256);

    function coins(uint256 i) external view returns (address);
}
