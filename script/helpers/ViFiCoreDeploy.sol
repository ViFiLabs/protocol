// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {stdToml} from "@forge-std/StdToml.sol";
import {ViFiCore} from "src/ViFiCore.sol";

/// @notice The deploy logic for `ViFiCore`, shared by the deploy script and the test suite.
/// @dev Dependency inversion, aave-v4 style: tests exercise THIS library directly and never
/// execute the script entry point, so the script shell stays a thin, untested wrapper around
/// broadcast + logging and needs no execution-context introspection. Anything worth testing
/// about a deploy belongs here, not in the script.
library ViFiCoreDeploy {
    using stdToml for string;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Deploy logic                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Governance comes from TOML, never from env vars, and must be set: reject an unset
    /// owner BEFORE broadcasting rather than leaving the core to revert on it downstream.
    function resolveGovernance(string memory toml) internal pure returns (address governance) {
        governance = toml.readAddress(".owner.address");
        require(governance != address(0), "config: owner.address unset");
    }

    function deploy(address governance) internal returns (ViFiCore core) {
        core = new ViFiCore(governance);
    }

    /// @dev Post-deploy self-test: verify the live contract against the config it was deployed
    /// from, so a misconfigured deploy reverts instead of shipping.
    function verify(ViFiCore core, address governance) internal view {
        require(address(core).code.length > 0, "core: no code");
        require(core.governance() == governance, "core: governance");
        require(core.governance() != address(0), "core: governance zero");
        require(address(core).code.length < 24_576, "core: over size limit");
    }
}
