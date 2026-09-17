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
/// @dev IT CARRIES ONE PREDICATE BECAUSE ONE HAS CONSUMERS. The Owner, Allocator and Guardian
/// predicates were removed when nothing read them; a predicate nothing calls is ABI surface a
/// reviewer has to reason about for no protocol benefit. Add one back when a contract needs it.
interface IVifiGovernance {
    /// @notice Whether `account` holds canon's Curator role: parameters, admissions, and the
    /// governance arm of `terminate`.
    /// @dev IT IS A PREDICATE AND NOT AN ADDRESS GETTER, deliberately. `AccessManager` stores a
    /// role as a SET — the Owner may appoint two Curators, or none, at any moment — so a
    /// `curator()` returning one address would be a register maintained beside that set, and a
    /// lie the moment a second holder existed. Reading membership cannot disagree with the store
    /// and follows a rotation in the same transaction.
    /// @dev A `true` ANSWER IS MEMBERSHIP, NOT A PERMISSION CHECK. It says nothing about any other
    /// role the same principal holds, and whether a holder may call a given door right now is
    /// `canCall`'s question -- which also accounts for execution delay, where this does not.
    /// @dev `MetaVifi` READS IT FOR CANON'S DEFEND ESCALATION: `onlyAllocatorWithinCapOrCurator`
    /// passes a caller it admits above the cap without charging the Allocator's budget. Because it
    /// ignores execution delay, that escalation is immediate for every Curator.
    function isCurator(address account) external view returns (bool);
}
