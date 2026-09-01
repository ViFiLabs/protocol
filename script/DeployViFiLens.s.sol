// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {Dollars} from "src/utils/Money.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice Deploys `ViFiLens` bound to an existing `ViFiCore`.
/// @dev Thin, untested shell (the `Deploy` library owns construction, the chain
/// guard, and the core-liveness require); adds broadcast, logging, post-deploy
/// self-tests that can actually fire, and a disposable run report.
/// Product-deploy shape: `make deploy-vifi-lens CORE=<address>`.
contract DeployViFiLens is Script {
    struct Deployment {
        ViFiLens lens;
        IViFiCore core;
        uint256 chainId;
    }

    string internal constant OUTPUT_DIR = "output/deployments/";

    function run(address core) public returns (Deployment memory deployment) {
        // Refuse an unsupported chain before broadcasting, the same as the core and
        // router scripts do through the USDC resolution they run first. The lens has
        // no chain-keyed dependency to resolve, so it asks for the check outright.
        Deploy.requireSupportedChain(block.chainid);

        IViFiCore viFiCore = IViFiCore(core);

        console.log("chain:      %s", block.chainid);
        console.log("ViFiCore:   %s", core);

        vm.startBroadcast(msg.sender);
        ViFiLens lens = Deploy.lens(viFiCore);
        vm.stopBroadcast();

        // Post-deploy self-tests that can fire: a live decode through the
        // published root, and the version marker. (A core() readback is a
        // constructor-set immutable and proves nothing.)
        Dollars aU = lens.float();
        require(bytes(lens.version()).length > 0, "version");
        console.log("ViFiLens:   %s", address(lens));
        console.log("float():    %s", Dollars.unwrap(aU));
        console.log("code size:  %s bytes", address(lens).code.length);
        _writeRunReport(address(lens), core);

        deployment = Deployment({lens: lens, core: viFiCore, chainId: block.chainid});
    }

    /// @dev Disposable report; the broadcast artifact remains authoritative.
    function _writeRunReport(address lens, address core) internal {
        vm.createDir(OUTPUT_DIR, true);
        string memory path = string.concat(OUTPUT_DIR, "vifi_lens.chain_", vm.toString(block.chainid), ".json");
        string memory report = vm.serializeAddress("report", "vifi_lens", lens);
        report = vm.serializeAddress("report", "vifi_core", core);
        vm.writeJson(report, path);
        console.log("report:     %s", path);
    }
}
