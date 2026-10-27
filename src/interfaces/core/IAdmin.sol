// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for the one-shot governance calls that bind the contracts the core talks to
interface IAdmin {
    /// @notice Binds vifiUSDC, the only address that may move USDC into or out of the float
    /// @dev Governance only, and only once: nothing can re-point it afterwards. Reverts on zero
    /// @param vault_ The vifiUSDC vault
    function setVault(address vault_) external;

    /// @notice Binds ViFiFactory, the only address that may register currencies
    /// @dev Governance only, and only once: nothing can re-point it afterwards. Reverts on zero
    /// @param factory_ The factory
    function setFactory(address factory_) external;

    /// @notice Binds VifiKeeper, the only address that may call the keeper-gated functions
    /// @dev Governance only, and only once: nothing can re-point it afterwards. Reverts on zero
    /// @param keeper_ The keeper
    function setKeeper(address keeper_) external;
}
