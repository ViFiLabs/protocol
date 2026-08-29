// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Airlock} from "src/libraries/Airlock.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The role ladders behind the core's privileged capital moves
/// (spec 9.1, governance 4.2).
/// @dev Stateless internal library in the v4 PoolManager pattern (spec 5):
/// members inline into ViFiCore at compile time. The gate lives here rather
/// than inline in the core body so the passage library carries its own
/// authority check, and so #39's role writers land beside the readers they
/// authorize.
///
/// Governance is an interim superuser at every rung until #39 lands the
/// production role wiring. It is a parameter rather than stored state because
/// the core holds it as an immutable, outside the namespaced storage.
library Governance {
    /// @notice governance 4.2's `onlyCurator()`: the Curator or above.
    /// @dev Registration changes the protocol's admitted currency set. The
    /// Allocator can move capital inside that set but cannot extend it. The
    /// Guardian can veto or pause and also cannot admit a currency.
    function requireAtLeastCurator(DataTypes.Roles storage roles, address governance) internal view {
        bool authorized = msg.sender == roles.curator || msg.sender == roles.owner || msg.sender == governance;
        require(authorized, Errors.VFC__NotRole(msg.sender, roles.curator));
    }

    /// @notice governance 4.2's `onlyAllocator()`: the Allocator or above.
    /// @dev A ladder, not an exact match. The Curator names the Allocator
    /// "within its own remit", and the MetaMorpho `onlyXRole` family that 4.2
    /// cites admits curator and owner at every rung, so an authority that may
    /// appoint the Allocator may also act as one. The Guardian stays out: it
    /// vetoes and pauses rather than moving capital, so mapping an unknown
    /// role onto it would be an authority it was never granted.
    function requireAtLeastAllocator(DataTypes.Roles storage roles, address governance) internal view {
        require(_atLeastAllocator(roles, governance), Errors.VFC__NotRole(msg.sender, roles.allocator));
    }

    /// @notice governance 4.2's `onlyAllocatorWithinCapOrCurator(bytes32, uint256)`.
    /// @dev "Allocator within the per-defend-window cap, or Curator without
    /// limit" (spec 3.7.4). Curator, Owner and interim governance pass
    /// unconditionally; only the Allocator is cap-checked. That is the same
    /// predicate the recorder charges on, so a Curator defend cannot consume
    /// the Allocator's window.
    /// @param headroom The `Delta C_U` this move creates, not the passage
    ///        amount. The cap guards the outcome, so the caller computes it
    ///        (`Airlock.headroomAdded`) and this gate enforces it.
    function requireAtLeastAllocatorWithinCap(
        DataTypes.Roles storage roles,
        address governance,
        DataTypes.VFE storage vfe,
        uint256 headroom
    ) internal view {
        if (msg.sender == roles.curator || msg.sender == roles.owner || msg.sender == governance) {
            return;
        }

        require(msg.sender == roles.allocator, Errors.VFC__NotRole(msg.sender, roles.allocator));

        // Past its budget the Allocator is not refused the move, it is refused
        // the AUTHORITY for it: the Curator rung above still executes the same
        // move, which is the holder the error names.
        require(Airlock.withinDefendCap(vfe, headroom), Errors.VFC__NotRole(msg.sender, roles.curator));
    }

    function _atLeastAllocator(DataTypes.Roles storage roles, address governance) private view returns (bool) {
        return msg.sender == roles.allocator || msg.sender == roles.curator || msg.sender == roles.owner
            || msg.sender == governance;
    }
}
