// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Immutable bindings for the vault-priced sUSDS adapter.
/// @dev Split out per AGENTS 2: the constructor lives here because it assigns
/// the immutables, and the validation with it, so FRE-PI ordering stays honest.
abstract contract SUSDSVaultAdapterStorage {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Storage Variables                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The savings vault itself, ERC-4626 over USDS. Unlike the bridged
    /// token an L2 carries, this one prices its own shares.
    IERC4626 internal immutable i_susds;

    /// @dev Whose position this values. Under core-custody the core holds the
    /// shares, so the adapter reads a balance that is never its own.
    address internal immutable i_core;

    /// @dev USDS is 18d and USDC 6d, and the adapter reports in USDC.
    uint256 internal constant USDS_TO_USDC_SCALE = 1e12;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Constructor                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @param _susds The Sky savings vault.
    /// @param _core The ViFiCore holding the shares.
    constructor(IERC4626 _susds, address _core) {
        require(address(_susds) != address(0), Errors.AYC__ZeroAddress());
        require(_core != address(0), Errors.AYC__ZeroAddress());

        i_susds = _susds;
        i_core = _core;
    }
}
