// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi} from "src/core/MetaVifi.sol";

/// @notice Immutable state of the read lens: the one core it decodes.
/// @dev The constructor lives here because it assigns the immutable
/// (AGENTS section 2): the zero check moves with it, so `ViFiLens`'s own
/// constructor stays a pass-through and the validation still runs before any
/// derived constructor body.
abstract contract ViFiLensStorage {
    error ZeroCore();

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Storage Variables                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Every getter reads this core's public surface; the lens holds
    /// no other state.
    MetaVifi internal immutable i_core;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Constructor                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    constructor(MetaVifi _core) {
        require(address(_core) != address(0), ZeroCore());
        i_core = _core;
    }
}
