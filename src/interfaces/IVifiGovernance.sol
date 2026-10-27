// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice The part of VifiGovernance the protocol's own contracts read
/// @dev VifiGovernance imports MetaVifi and VifiKeeper, so they hold this interface instead. VifiGovernance
/// implements it, so a renamed function fails the build rather than silently answering false. Role checks are
/// not here: gated functions ask the access manager's canCall
interface IVifiGovernance {
    /// @notice Returns whether account holds the Curator role
    /// @dev Role membership only: it ignores execution delay, and canCall is what says whether a holder may call
    /// a function now. MetaVifi's defend gate admits a Curator above the Allocator's cap on this answer, with no
    /// delay
    /// @param account The address to check
    /// @return Whether account is a Curator
    function isCurator(address account) external view returns (bool);
}
