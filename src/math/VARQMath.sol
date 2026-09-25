// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice The exact-out forms of VARQ's two swaps. Both are stubs until the maths team's
/// derivations land, so an exact-out expansion or contraction reverts by name (D106). Exact-in is
/// today's maths, unchanged, and does not pass through here.
library VARQMath {
    error NotImplemented();

    /// @notice The USDC an expansion needs to deliver exactly `ftOut` of FT. Not yet derived.
    function usdcInForFtOut(uint256) internal pure returns (uint256) {
        revert NotImplemented();
    }

    /// @notice The FT a contraction needs to deliver exactly `usdcOut` of USDC. Not yet derived.
    function ftInForUsdcOut(uint256) internal pure returns (uint256) {
        revert NotImplemented();
    }
}
