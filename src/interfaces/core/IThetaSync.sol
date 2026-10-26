// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for the call a currency's ssAMM hook makes into the core after a swap
interface IThetaSync {
    /// @notice Moves a currency's theta breach clock after a swap on its ssAMM book
    /// @dev Only that currency's ssAMM hook may call it
    /// @param id The currency
    function syncTheta(bytes32 id) external;
}
