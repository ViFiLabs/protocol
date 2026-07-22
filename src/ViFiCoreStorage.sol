// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Errors} from "src/utils/Errors.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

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

    /// @notice The published ERC-7201 namespace root for `CoreStorage`
    /// (spec 6.5): every off-chain reader and the lens compute field offsets
    /// from this constant, and being immutable the layout is permanent.
    /// @dev Precomputed from the expression below (assembly can only reference
    /// literal constants); the test suite asserts constant == expression.
    // keccak256(abi.encode(uint256(keccak256("vifi.core.main")) - 1)) & ~bytes32(uint256(0xff));
    bytes32 internal constant CORE_STORAGE_ROOT = 0x6711cf63105b4bc8a0325d65a62541c5b0e9ad9f71a4940096e9bef12b929200;

    /// @dev The single door to ViFiCore's namespaced state. Inherited v4-core
    /// bases keep their own sequential slots; a 7201 root cannot collide with
    /// them (spec 6.5).
    function _coreStorage() internal pure returns (DataTypes.CoreStorage storage $) {
        assembly ("memory-safe") {
            $.slot := CORE_STORAGE_ROOT
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Constructor                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    constructor(address _governance) {
        require(_governance != address(0), Errors.VFC__ZeroGovernance());

        i_governance = _governance;
    }
}
