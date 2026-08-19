// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ViFiCore} from "src/ViFiCore.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {Dollars} from "src/utils/Money.sol";

/// @notice Deploys the whole ViFi system - Core, Router, Lens - in one run.
/// @dev Thin, untested shell over the same `Deploy` library the individual
/// scripts use: no construction logic lives here, only sequencing, broadcast,
/// logging, and the run report. One broadcast block sends all three CREATEs
/// as one script run - `--slow` (Makefile's shared FORGE_SCRIPT_FLAGS) sends
/// them one at a time and waits for each receipt, so the dependency (Router
/// and Lens both bind an already-deployed Core) never races.
///
/// Not a replacement for the individual scripts (DeployViFiCore,
/// DeployViFiRouter, DeployViFiLens) - those still exist for deploying or
/// redeploying one piece against an already-live system. This is the
/// fresh-system path.
contract DeployViFiSystem is Script {
    struct Deployment {
        ViFiCore core;
        ViFiRouter router;
        ViFiLens lens;
        address governance;
        address usdc;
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

        // Explicit sender: the keystore account passed via `--account`, never a raw private key.
        vm.startBroadcast(msg.sender);
        ViFiCore core = Deploy.core(governance, usdc);
        ViFiRouter router = Deploy.router(core, usdc);
        ViFiLens lens = Deploy.lens(core);
        vm.stopBroadcast();

        // Post-deploy self-tests that can fire, as DeployViFiLens runs alone: a
        // live decode through the published root, and the version marker.
        Dollars aU = lens.float();
        require(bytes(lens.version()).length > 0, "version");

        console.log("ViFiCore:   %s", address(core));
        console.log("code size:  %s bytes", address(core).code.length);
        console.log("ViFiRouter: %s", address(router));
        console.log("code size:  %s bytes", address(router).code.length);
        console.log("ViFiLens:   %s", address(lens));
        console.log("code size:  %s bytes", address(lens).code.length);
        console.log("float():    %s", Dollars.unwrap(aU));

        _writeRunReport(address(core), address(router), address(lens), usdc);

        deployment = Deployment({
            core: core, router: router, lens: lens, governance: governance, usdc: usdc, chainId: block.chainid
        });
    }

    /// @dev Disposable log of the last run for this chain, written unconditionally: `output/` is
    /// gitignored, so a dry-run or failed-send address recorded here misleads nobody. Deployed
    /// addresses are read from the committed `broadcast/` artifact, never from here.
    function _writeRunReport(address core, address router, address lens, address usdc) internal {
        vm.createDir(OUTPUT_DIR, true);
        string memory path = string.concat(OUTPUT_DIR, "vifi_system.chain_", vm.toString(block.chainid), ".json");
        string memory report = vm.serializeAddress("report", "vifi_core", core);
        report = vm.serializeAddress("report", "vifi_router", router);
        report = vm.serializeAddress("report", "vifi_lens", lens);
        report = vm.serializeAddress("report", "usdc", usdc);
        vm.writeJson(report, path);
        console.log("report:     %s", path);
    }
}
