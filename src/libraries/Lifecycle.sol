// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Lifecycle - genesis and termination (spec 7); recall and the
/// shortfall waterfall defer to their own specs (spec 7.3, 11).
/// @dev Stateless internal library in the v4 PoolManager pattern (spec 5,
/// https://github.com/ViFiLabs/protocol_design_docs/blob/main/tech-spec/vificore-tech-spec.md#5-interfaces-bases-and-libraries):
/// members inline into ViFiCore at compile time. State-touching members take the
/// `CoreStorage` struct (#22) as their first `storage` parameter and attach via
/// `using Lifecycle for CoreStorage` - never `using ... for *`. Bodies land with
/// their tickets: registerCurrency genesis #36, termination doors and the rate
/// lock #54.
library Lifecycle {}
