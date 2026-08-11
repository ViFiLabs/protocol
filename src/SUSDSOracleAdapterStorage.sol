// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ISSROracle} from "src/interfaces/ISSROracle.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Immutable bindings for the sUSDS adapter.
/// @dev Split out per AGENTS 2: the constructor lives here because it assigns
/// the immutables, and the validation with it, so FRE-PI ordering stays honest.
abstract contract SUSDSOracleAdapterStorage {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Storage Variables                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/

    /// @dev The bridged sUSDS token. Read for its balance only: on an L2 it
    /// carries no vault surface, so it cannot price itself.
    IERC20 internal immutable i_susds;

    /// @dev Where the price per share comes from instead. Spark's cross-chain
    /// SSR oracle, syncing `ssr`/`chi`/`rho` over the canonical bridge and
    /// extrapolating the exact rate forward between syncs.
    ISSROracle internal immutable i_ssrOracle;

    /// @dev Whose position this values. Under core-custody the core holds the
    /// shares, so the adapter reads a balance that is never its own.
    address internal immutable i_core;

    /// @dev USDS is 18d and USDC 6d, and the adapter reports in USDC.
    uint256 internal constant USDS_TO_USDC_SCALE = 1e12;

    /// @dev The oracle's rate precision, Sky's ray.
    uint256 internal constant RAY = 1e27;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Constructor                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @param _susds The bridged sUSDS token.
    /// @param _ssrOracle Spark's cross-chain SSR oracle for this chain.
    /// @param _core The ViFiCore holding the shares.
    constructor(IERC20 _susds, ISSROracle _ssrOracle, address _core) {
        require(address(_susds) != address(0), Errors.AYC__ZeroAddress());
        require(address(_ssrOracle) != address(0), Errors.AYC__ZeroAddress());
        require(_core != address(0), Errors.AYC__ZeroAddress());

        i_susds = _susds;
        i_ssrOracle = _ssrOracle;
        i_core = _core;
    }
}
