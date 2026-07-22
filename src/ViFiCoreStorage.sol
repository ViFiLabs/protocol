// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Errors} from "src/utils/Errors.sol";

/// @notice State for `ViFiCore`, split out so the core itself reads as logic only.
/// @dev Inherited by `ViFiCore`; never deployed on its own. Holds state declarations and their
/// construction-time wiring, nothing else - no external functions, no protocol logic.
///
/// The constructor lives here rather than in `ViFiCore` because `i_governance` is `immutable`:
/// Solidity requires an immutable to be assigned in the constructor of the contract that DECLARES
/// it, so a derived constructor cannot write it. Validation sits here too, which keeps FRE-PI's
/// Requirements-before-Effects ordering intact - a check in the derived constructor's body would
/// run AFTER this assignment, not before.
///
/// Storage layout is append-only: new variables go at the END, below the last declaration. Not
/// an upgradeability concern - there is no proxy and the posture is immutable, so a redeploy
/// gets a fresh layout - but off-chain consumers (subgraph, indexers, tooling) hardcode storage
/// slot numbers, and stable ordering keeps cross-version layout diffs legible.
abstract contract ViFiCoreStorage {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Storage Variables                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Read by `ViFiCore.governance()`. Immutable, so it occupies bytecode, not a slot.
    address internal immutable i_governance;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Constructor                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    constructor(address _governance) {
        require(_governance != address(0), Errors.VFC__ZeroGovernance());

        i_governance = _governance;
    }
}
