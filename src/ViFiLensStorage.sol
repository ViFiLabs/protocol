// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi} from "src/MetaVifi.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Immutable state of the read lens: the one core it reads.
/// @dev The constructor lives here because it assigns the immutable, so the zero check runs before any derived
/// constructor body.
abstract contract ViFiLensStorage {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Storage Variables                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Every getter reads this core's public functions; the lens holds no other state.
    MetaVifi internal immutable i_metaVifi;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Constructor                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    constructor(MetaVifi _metaVifi) {
        require(address(_metaVifi) != address(0), Errors.Lens__ZeroMetaVifi());
        i_metaVifi = _metaVifi;
    }
}
