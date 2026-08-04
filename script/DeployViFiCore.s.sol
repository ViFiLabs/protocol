// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ViFiCore} from "src/ViFiCore.sol";

/// @notice Deploys `ViFiCore` against the config for the current chain.
/// @dev Thin, untested shell: all deploy logic (config resolution and deployment)
/// lives in the shared `Deploy` library, which the test suite exercises directly. This
/// contract only adds what cannot run under test: broadcast, logging, and the run report.
///
/// Chain binding lives at the invocation layer: each Makefile deploy recipe pins `--chain-id`,
/// which forge checks against the RPC before running. The script itself is chain-agnostic and
/// reads `block.chainid` only to name the run report.
///
/// The run report under `output/` is a disposable, gitignored log of the last run - aave-v4
/// style. The committed record of a deployment is the `broadcast/` artifact forge writes.
contract DeployViFiCore is Script {
    /// @notice What the deploy produced. Returned rich so callers can assert on it.
    struct Deployment {
        ViFiCore core;
        address governance;
        uint256 chainId;
    }

    string internal constant DEFAULT_CONFIG_PATH = "config.toml";
    string internal constant OUTPUT_DIR = "output/deployments/";

    function run() public returns (Deployment memory deployment) {
        address governance = Deploy.resolveGovernance(vm.readFile(DEFAULT_CONFIG_PATH));
        address usdc = Deploy.resolveUsdc(block.chainid);

        console.log("chain:      %s", block.chainid);
        console.log("governance: %s", governance);
        console.log("USDC:       %s", usdc);
        console.log("USDC:       %s", usdc);

        // Explicit sender: the keystore account passed via `--account`, never a raw private key.
        vm.startBroadcast(msg.sender);
        ViFiCore core = Deploy.core(governance, usdc);
        vm.stopBroadcast();

        console.log("ViFiCore:   %s", address(core));
        console.log("code size:  %s bytes", address(core).code.length);

        _writeRunReport(address(core));

        deployment = Deployment({core: core, governance: governance, chainId: block.chainid});
    }

    /// @dev Disposable log of the last run for this chain, written unconditionally: `output/` is
    /// gitignored, so a dry-run or failed-send address recorded here misleads nobody. Deployed
    /// addresses are read from the committed `broadcast/` artifacts, never from here.
    function _writeRunReport(address core) internal {
        vm.createDir(OUTPUT_DIR, true);
        string memory path = string.concat(OUTPUT_DIR, "vifi_core.chain_", vm.toString(block.chainid), ".json");
        vm.writeJson(vm.serializeAddress("report", "vifi_core", core), path);
        console.log("report:     %s", path);
    }
}
