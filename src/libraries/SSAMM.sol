// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Errors} from "src/utils/Errors.sol";

/// @notice SSAMM - the StableSwap curve and the Guarantor commitment layer:
/// shares and beta-rent (spec 3.3-3.5).
/// @dev Stateless internal library in the v4 PoolManager pattern (spec 5,
/// https://github.com/ViFiLabs/protocol_design_docs/blob/main/tech-spec/vificore-tech-spec.md#5-interfaces-bases-and-libraries):
/// members inline into ViFiCore at compile time. State-touching members take the
/// `CoreStorage` struct (#22) as their first `storage` parameter and attach via
/// `using SSAMM for CoreStorage` - never `using ... for *`. Bodies land with
/// their tickets: stable swap #41, Guarantor join #43 / leave #44, rent #47,
/// genesis book seeding #50.
library SSAMM {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Pure Math                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice StableSwap invariant `D` for a two-asset book, via Newton iteration.
    /// @dev Args `(x, y, aSS)`: the two reserves, 18d WAD and pre-normalized (spec 6.6), and the
    ///      raw `A_ss`.
    function computeD(uint256, uint256, uint256) internal pure returns (uint256) {
        revert Errors.SSAMM__NotImplemented();
    }
}
