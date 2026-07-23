// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Errors} from "src/utils/Errors.sol";

/// @notice VARQ - expansion and contraction, the rates, funding lambda, the exit
/// quadratic, and the vpAMM (spec 3.1-3.2); propagates the vFiat proxy ERC-20
/// `Transfer` on the mint/burn it performs (spec 6.3).
/// @dev Stateless internal library in the v4 PoolManager pattern (spec 5,
/// https://github.com/ViFiLabs/protocol_design_docs/blob/main/tech-spec/vificore-tech-spec.md#5-interfaces-bases-and-libraries):
/// members inline into ViFiCore at compile time. State-touching members take the
/// `CoreStorage` struct (#22) as their first `storage` parameter and attach via
/// `using VARQ for CoreStorage` - never `using ... for *`. Bodies land with their
/// tickets: expansion #30, contraction #35, exit quadratic #23.
library VARQ {
    /// @notice Exit-quadratic root (CM Def. 7 optimal Delta_R). Pure math:
    /// scalars only, no storage.
    /// @dev Provisional parameter shape (pool reserves, protocol rate, fiat in);
    /// the list is finalized with #23, which brings the body.
    function optimalR(uint256, uint256, uint256, uint256) internal pure returns (uint256) {
        revert Errors.ViFi__NotImplemented();
    }

    /// @notice Integer square root, floored. Pure math: scalars only, no storage.
    /// @dev Body lands with #23 alongside its exit-quadratic consumer.
    function sqrt(uint256) internal pure returns (uint256) {
        revert Errors.ViFi__NotImplemented();
    }
}
