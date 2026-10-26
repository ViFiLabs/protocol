// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for how the core moves dollars between the float, each currency's hub, and its convergence purse
interface IAirlock {
    /// @notice Commits float to a currency's hub
    /// @dev Governance only, through the Allocator. A reclassification: no USDC moves and the vault's net asset
    /// value does not change. Reverts above the deployable float, and for a terminated or paused currency
    /// @param id The currency
    /// @param amount The float to commit, in USDC 6 dp
    function pushToHub(bytes32 id, uint256 amount) external;

    /// @notice Returns undeployed hub dollars of a currency to the float
    /// @dev Governance only, through the Allocator. The only way committed value returns to the float. The
    /// mirror of pushToHub. Reverts above that currency's hub, and for a terminated or paused currency
    /// @param id The currency
    /// @param amount The hub dollars to return, in USDC 6 dp
    function pullFromHub(bytes32 id, uint256 amount) external;

    /// @notice Moves hub dollars into a currency's convergence purse, where they pay for repricing
    /// @dev The Allocator may spend up to the defend cap inside the defend window; the Curator is not capped.
    /// Does not change the vault's net asset value. Reverts for a terminated or paused currency
    /// @param id The currency
    /// @param d The hub dollars to move, in USDC 6 dp
    function deployHubToHeadroom(bytes32 id, uint256 d) external;

    /// @notice Moves the purse's excess over the reserve-ratio cap back to the hub
    /// @dev Permissionless, because the cap is fixed and the rest is arithmetic. Rounds so the purse stays at or
    /// above the cap. Reverts when the currency is inside the cap, and for a terminated currency
    /// @param id The currency
    /// @return e The dollars moved to the hub, in USDC 6 dp
    function convertExcessHeadroom(bytes32 id) external returns (uint256 e);

    /// @notice Returns the most the Allocator may spend into purses in one defend window, as a share of the
    /// escrow, in bps
    /// @return The cap, in bps
    function defendCapBps() external view returns (uint256);

    /// @notice Returns the length of the defend window
    /// @return The window, in seconds
    function defendWindow() external view returns (uint256);

    /// @notice Returns what the Allocator has spent into a currency's purse inside the current defend window
    /// @param id The currency
    /// @return The amount, in USDC 6 dp
    function defendSpentOf(bytes32 id) external view returns (uint256);

    /// @notice Returns the cap on a currency's reserve ratio, fixed when the core is built
    /// @dev At least 1, so the cap never lets the purse be harvested below the escrow behind live claims
    /// @return The cap, WAD
    function rrMax() external view returns (uint256);
}
