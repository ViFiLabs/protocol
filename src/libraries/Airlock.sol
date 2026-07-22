// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Airlock - the signed mark and the reallocate passages, P4-P8
/// (spec 3.7).
/// @dev Stateless internal library in the v4 PoolManager pattern (spec 5,
/// https://github.com/ViFiLabs/protocol_design_docs/blob/main/tech-spec/vificore-tech-spec.md#5-interfaces-bases-and-libraries):
/// members inline into ViFiCore at compile time. State-touching members take the
/// `CoreStorage` struct (#22) as their first `storage` parameter and attach via
/// `using Airlock for CoreStorage` - never `using ... for *`. Bodies land with
/// their tickets: mark P4/P4- #45, vent #49, reallocate batch #51.
library Airlock {}
