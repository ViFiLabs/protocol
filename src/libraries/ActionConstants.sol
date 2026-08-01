// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Sentinels used inside ViFi action parameters.
/// @dev Descends from v4-periphery's `ActionConstants.sol`. ViFi keeps only the
/// sentinels used by its full-width delta-key action surface.
library ActionConstants {
    /// @notice Resolves to the router's current positive delta in the primitive's input asset.
    uint256 internal constant OPEN_DELTA = 0;

    /// @notice Maps an action recipient to the caller recorded at plan entry.
    address internal constant MSG_SENDER = address(1);

    /// @notice Maps an action recipient to the router itself.
    address internal constant ADDRESS_THIS = address(2);
}
