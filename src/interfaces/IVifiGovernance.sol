// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice The part of `VifiGovernance` the protocol's own contracts read, and the whole of it.
/// @dev IT EXISTS TO BREAK AN IMPORT CYCLE, AND THEN EARNS ITS KEEP TWICE OVER. `VifiGovernance`
/// imports `MetaVifi` and `ViFiFactory` to compile their selectors into its role table, so
/// neither of those may import `VifiGovernance` back. This interface is what they hold instead.
/// @dev `VifiGovernance` IMPLEMENTS IT, which is the second reason. A hand-written interface that
/// merely happened to match would drift the first time the veneer was renamed, and the drift
/// would be silent: a call to a selector nothing implements returns empty data rather than
/// reverting cleanly, so `isCurator` would answer `false` for the real Curator and the defend-cap
/// escalation would quietly stop working. Declaring the inheritance makes that a build error.
/// @dev THE ROLE CHECKS ARE NOT HERE. `canCall` is `AccessManager`'s own ABI and the gates read it
/// through `IAccessManager`; this carries only the named veneer, which is ViFi's.
interface IVifiGovernance {
    /// @notice Whether `account` holds canon's Owner role, `AccessManager.ADMIN_ROLE`.
    /// @dev THE OWNER MAY APPOINT, NOT ACT (D81). `AccessManager.hasRole` is plain membership
    /// with no admin fallthrough, so an address this reports true for is NOT thereby admitted at
    /// a Curator-gated or Allocator-gated door — it must grant itself that role first, which is a
    /// transaction and an event rather than a silent path through every gate.
    /// @dev THAT IS CANON RATHER THAN A LIMITATION. The governance spec's Owner row reads "the
    /// root of the appointment tree; holds no operational power", so a consumer reading this
    /// predicate must NOT treat a true answer as authority over anything but the appointment
    /// surface.
    function isOwner(address account) external view returns (bool);

    /// @notice Whether `account` holds canon's Curator role: parameters, admissions, the
    /// escalated defend, and the governance arm of `terminate`.
    /// @dev IT IS A PREDICATE AND NOT AN ADDRESS GETTER, deliberately. `AccessManager` stores a
    /// role as a SET — the Owner may appoint two Curators, or none, at any moment — so a
    /// `curator()` returning one address would be a register maintained beside that set, and a
    /// lie the moment a second holder existed. Reading membership cannot disagree with the store
    /// and follows a rotation in the same transaction.
    function isCurator(address account) external view returns (bool);

    /// @notice Whether `account` holds canon's Allocator role: the deploy and withdraw surface.
    /// @dev THE CURATOR HOLDS IT TOO, by construction rather than by accident. `AccessManager`
    /// maps one selector to exactly one role id, while canon wants `deployHubToHeadroom` open to
    /// the Allocator within its cap and to the Curator above it; the selector takes the
    /// Allocator's role and the core skips its cap for a caller `isCurator` admits.
    function isAllocator(address account) external view returns (bool);

    /// @notice Whether `account` holds canon's Guardian role: the pause, the co-sign, and the
    /// veto (`AccessManager.cancel`, reached through `setRoleGuardian`).
    function isGuardian(address account) external view returns (bool);
}
