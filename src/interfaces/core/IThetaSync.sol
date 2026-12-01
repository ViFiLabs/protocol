// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for the call a currency's ssAMM hook makes into the core after a swap
interface IThetaSync {
    /// @notice Updates id's theta breach clock after a swap on its ssAMM
    /// @dev Only that currency's ssAMM hook may call it. Reverts once the currency is terminated,
    /// which also reverts the swap that made the call
    /// @param id The currency swapped
    function syncTheta(bytes32 id) external;
}
