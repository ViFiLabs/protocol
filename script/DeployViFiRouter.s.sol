// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {ViFiRouterDeploy} from "script/helpers/ViFiRouterDeploy.sol";

/// @notice Deploys `ViFiRouter` for the core recorded by the current chain's latest core broadcast.
/// @dev Thin, untested shell. The helper owns artifact parsing, canonical USDC resolution,
/// construction, and post-deploy verification; this shell adds broadcast, logging, and a
/// disposable run report only.
contract DeployViFiRouter is Script {
    struct Deployment {
        ViFiRouter router;
        IViFiCore core;
        address usdc;
        uint256 chainId;
    }

    string internal constant OUTPUT_DIR = "output/deployments/";

    /// @notice Resolves configuration, broadcasts deployment, verifies wiring, and writes a report.
    /// @return deployment Router, dependencies, and chain id used by this run.
    function run() public returns (Deployment memory deployment) {
        string memory coreArtifact = ViFiRouterDeploy.coreBroadcastPath(block.chainid);
        IViFiCore core = ViFiRouterDeploy.resolveCore(vm.readFile(coreArtifact));
        address usdc = ViFiRouterDeploy.resolveUsdc(block.chainid);

        console.log("chain:      %s", block.chainid);
        console.log("ViFiCore:   %s", address(core));
        console.log("USDC:       %s", usdc);

        vm.startBroadcast(msg.sender);
        ViFiRouter router = ViFiRouterDeploy.deploy(core, usdc);
        vm.stopBroadcast();

        ViFiRouterDeploy.verify(router, core, usdc);

        console.log("ViFiRouter: %s", address(router));
        console.log("code size:  %s bytes", address(router).code.length);
        _writeRunReport(address(router), address(core), usdc);

        deployment = Deployment({router: router, core: core, usdc: usdc, chainId: block.chainid});
    }

    /// @dev Writes a disposable report; the broadcast artifact remains authoritative.
    function _writeRunReport(address router, address core, address usdc) internal {
        vm.createDir(OUTPUT_DIR, true);
        string memory path = string.concat(OUTPUT_DIR, "vifi_router.chain_", vm.toString(block.chainid), ".json");
        string memory report = vm.serializeAddress("report", "vifi_router", router);
        report = vm.serializeAddress("report", "vifi_core", core);
        report = vm.serializeAddress("report", "usdc", usdc);
        vm.writeJson(report, path);
        console.log("report:     %s", path);
    }
}
