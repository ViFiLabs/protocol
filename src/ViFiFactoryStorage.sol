// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Mutable state of `ViFiFactory`: the record of the hooks it has shown to be first-party code.
abstract contract ViFiFactoryStorage {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Storage Variables                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Whether `hook` was shown by `ViFiFactory.attestHook` to be the first-party ssAMM or VARQ hook
    /// code this factory builds against. `createCurrency` admits a hook only when this is set.
    /// @dev Append-only. A hook's code cannot change at its address, so an entry never expires.
    mapping(address hook => bool attested) public isFirstPartyHook;
}
