// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Errors} from "src/utils/Errors.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {CoreSlots} from "src/libraries/CoreSlots.sol";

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

    /// @dev The protocol's USDC boundary asset. Bound here, not passed per
    /// call: a primitive books the external leg against this address, so a
    /// caller-named token could settle an expansion with a worthless asset.
    /// The router constructor verifies that its own binding agrees with this
    /// one (spec 6.6, and the I7 custody read once it lands).
    address internal immutable i_usdc;

    /// @dev Local alias for the shared root used by every slot consumer.
    bytes32 internal constant CORE_STORAGE_ROOT = CoreSlots.CORE_STORAGE_ROOT;

    /// @dev The up-scale from USDC's native 6d into the 18d ledger (spec 6.6).
    /// A constant, not a read: 6 decimals is what makes an asset admissible as
    /// the boundary, so it is fixed at the singleton, per `MoneyLibrary`.
    uint256 internal constant USDC_SCALE = 1e12;

    /// @dev The single door to ViFiCore's namespaced state. Inherited v4-core
    /// bases keep their own sequential slots; a 7201 root cannot collide with
    /// them (spec 6.5).
    function _coreStorage() internal pure returns (DataTypes.CoreStorage storage $) {
        bytes32 root = CORE_STORAGE_ROOT;
        assembly ("memory-safe") {
            $.slot := root
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Constructor                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    constructor(address _governance, address _usdc) {
        require(_governance != address(0), Errors.VFC__ZeroGovernance());
        require(_usdc != address(0), Errors.VFC__ZeroUsdc());

        i_governance = _governance;
        i_usdc = _usdc;
    }
}
