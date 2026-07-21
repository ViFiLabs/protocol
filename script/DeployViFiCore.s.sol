// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {stdToml} from "@forge-std/StdToml.sol";
import {ForgeContext} from "script/helpers/ForgeContext.sol";
import {ViFiCore} from "src/ViFiCore.sol";

/// @notice Deploys `ViFiCore` against the config for the current chain.
/// @dev Doubles as a deployment self-test: `run()` ends in a block of `require` assertions that
/// verify the live contract against the config it was deployed from, so a misconfigured deploy
/// reverts instead of shipping.
///
/// Chain binding lives at the invocation layer: each Makefile deploy recipe pins `--chain-id`,
/// which forge checks against the RPC before running. The script itself is chain-agnostic and
/// reads `block.chainid` only to name the registry file.
contract DeployViFiCore is Script {
    using stdToml for string;

    /// @notice What the deploy produced. Returned rich so tests can assert on it.
    struct Deployment {
        ViFiCore core;
        address governance;
        uint256 chainId;
    }

    string internal constant DEFAULT_CONFIG_PATH = "config.toml";

    /// @dev Names both the registry file and its single key.
    string internal constant REGISTRY_KEY = "vifi_core";

    /// @dev Overridden by `setConfigToml` so tests can drive the script without touching disk.
    string internal configTomlOverride;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Test hooks                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Inject config contents directly, bypassing the file read.
    function setConfigToml(string memory toml) external {
        configTomlOverride = toml;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Entry point                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function run() public returns (Deployment memory deployment) {
        address governance = _resolveGovernance();

        console.log("chain:      %s", block.chainid);
        console.log("governance: %s", governance);

        // Explicit sender: the keystore account passed via `--account`, never a raw private key.
        vm.startBroadcast(msg.sender);
        ViFiCore core = new ViFiCore(governance);
        vm.stopBroadcast();

        console.log("ViFiCore:   %s", address(core));
        console.log("code size:  %s bytes", address(core).code.length);

        // === Post-deploy self-test: verify the live system against its intended config. ===
        require(address(core).code.length > 0, "core: no code");
        require(core.governance() == governance, "core: governance");
        require(core.governance() != address(0), "core: governance zero");
        require(address(core).code.length < 24_576, "core: over size limit");

        _recordDeployment(address(core));

        deployment = Deployment({core: core, governance: governance, chainId: block.chainid});
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Internal functions                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Addresses come from TOML, never from env vars. Env carries RPC/secrets/mode only.
    function _resolveGovernance() internal view returns (address governance) {
        governance = _configToml().readAddress(".owner.address");
        require(governance != address(0), "config: owner.address unset");
    }

    function _configToml() internal view returns (string memory) {
        if (bytes(configTomlOverride).length != 0) return configTomlOverride;
        return vm.readFile(DEFAULT_CONFIG_PATH);
    }

    /// @dev Records the deployed address in the machine-written JSON registry.
    ///
    /// Deliberately NOT `vm.writeToml` into `config.toml`. That cheatcode rebuilds the file from
    /// parsed values, which destroys every comment in it - `config.toml` is human-edited and stays
    /// read-only to this script. JSON carries no comments to lose, which is exactly why the
    /// machine-written half of the config lives there.
    ///
    /// Gated on BROADCAST, not merely "not a test": a `--simulate` run must leave the registry
    /// untouched, because the address it computes belongs to a transaction that was never mined.
    function _recordDeployment(address core) internal {
        string memory path = _registryPath();

        if (!ForgeContext.isBroadcastContext(vm)) {
            console.log("dry run: registry NOT written (would be %s)", path);
            return;
        }

        string memory json = vm.serializeAddress("registry", REGISTRY_KEY, core);
        vm.writeJson(json, path);

        console.log("registry:   %s", path);
    }

    /// @dev Per-chain registry filename: deployments.<thing>.chain_<chainId>.json
    function _registryPath() internal view returns (string memory) {
        return string.concat("script/config/deployments.", REGISTRY_KEY, ".chain_", vm.toString(block.chainid), ".json");
    }
}
