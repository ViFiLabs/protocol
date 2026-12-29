// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for moving dollars between the float, each currency's hub, and its headroom
/// @dev A currency's hub holds dollars committed to it but not yet used. Its headroom is the escrow above
/// what its redemption tokens are owed, and pays for repricing. None of these moves transfers USDC or
/// changes the vault's NAV
interface IAirlock {
    /// @notice Commits amount of the float to id's hub
    /// @dev Allocator only, through governance. Reverts above deployableFloat, or while id is terminated. While
    /// the currency's OTC reverse door is posted, also reverts when the hub after the push would exceed a quarter of
    /// the currency's provision. The Guardian pause does not stop it
    /// @param id The currency
    /// @param amount The dollars to commit, in USDC 6 dp
    function pushToHub(bytes32 id, uint256 amount) external;

    /// @notice Returns amount of id's hub to the float
    /// @dev Allocator only, through governance. The only way dollars committed to a currency return to the
    /// float. Reverts above the hub balance, or while id is terminated. The Guardian pause does not stop it
    /// @param id The currency
    /// @param amount The dollars to return, in USDC 6 dp
    function pullFromHub(bytes32 id, uint256 amount) external;

    /// @notice Moves d of id's hub into its headroom
    /// @dev The Allocator may move up to the defend cap in each defend window, and the Curator any amount. The cap
    /// is a share of the currency's escrow and hub read at the call, so a push to the hub raises it, and it limits
    /// this door only: other calls can also raise headroom. Reverts above the hub balance, or while id is
    /// terminated. The Guardian pause does not stop it
    /// @param id The currency
    /// @param d The dollars to move, in USDC 6 dp
    function deployHubToHeadroom(bytes32 id, uint256 d) external;

    /// @notice Moves id's headroom above the rrMax cap back to its hub
    /// @dev Permissionless. The excess is measured against the redemption supply at the time of the call, so after
    /// a contraction it includes headroom that a later expansion needs. Only deployHubToHeadroom returns vented
    /// dollars to headroom. Reverts when there is no excess, or when id is terminated. Rounds so the headroom
    /// left is at or above the cap
    /// @param id The currency
    /// @return e The dollars moved, in USDC 6 dp
    function convertExcessHeadroom(bytes32 id) external returns (uint256 e);
}
