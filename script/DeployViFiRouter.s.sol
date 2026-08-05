// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice Deploys `ViFiRouter` bound to an existing `ViFiCore`.
/// @dev Thin, untested shell. The `Deploy` library owns canonical USDC
/// resolution and construction, including the core-liveness require; this
/// shell adds broadcast, logging, and a disposable run report only. The core chains in
/// as a `run` argument, v4-periphery's product-deploy shape: the Make target
/// passes `CORE=<address>` via `--sig "run(address)"`, the operator having
/// read it from this chain's committed ViFiCore broadcast artifact or the
/// chain.
contract DeployViFiRouter is Script {
    struct Deployment {
        ViFiRouter router;
        IViFiCore core;
        address usdc;
        uint256 chainId;
    }

    string internal constant OUTPUT_DIR = "output/deployments/";

    /// @notice Deploys against `core`; the router constructor verifies its USDC binding, and this writes a report.
    /// @param core The deployed ViFiCore this router binds immutably.
    /// @return deployment Router, dependencies, and chain id used by this run.
    function run(address core) public returns (Deployment memory deployment) {
        IViFiCore viFiCore = IViFiCore(core);
        address usdc = Deploy.resolveUsdc(block.chainid);

        console.log("chain:      %s", block.chainid);
        console.log("ViFiCore:   %s", core);
        console.log("USDC:       %s", usdc);

        vm.startBroadcast(msg.sender);
        ViFiRouter router = Deploy.router(viFiCore, usdc);
        vm.stopBroadcast();

        console.log("ViFiRouter: %s", address(router));
        console.log("code size:  %s bytes", address(router).code.length);
        _writeRunReport(address(router), core, usdc);

        deployment = Deployment({router: router, core: viFiCore, usdc: usdc, chainId: block.chainid});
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
