// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Valuations - NAV, coverage, the Slippage Wall, and the I1-I10
/// identity checks the post-hook asserts (spec 5).
/// @dev Stateless internal library in the v4 PoolManager pattern (spec 5,
/// https://github.com/ViFiLabs/protocol_design_docs/blob/main/tech-spec/vificore-tech-spec.md#5-interfaces-bases-and-libraries):
/// members inline into ViFiCore at compile time. State-touching members take the
/// `CoreStorage` struct (#22) as their first `storage` parameter and attach via
/// `using Valuations for CoreStorage` - never `using ... for *`. Bodies land
/// with their tickets: invariant assert suite I1-I10 #33, nav #34 / #37.
library Valuations {}
