// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice Deploys `ViFiRouter` against an existing core, step 1 of 3 after `DeployVifi`.
/// @dev Thin, untested shell: the construction lives in `script/helpers/Deploy.sol`. This contract
/// adds broadcast, logging and the run report.
///
/// # NOTHING IS BOUND
///
/// `expansion` and `contraction` are permissionless (D105): the core pays whoever calls it through
/// `IVARQCallback` and never names a router. So this script holds no role, any key may sign it,
/// and a currency created before the router existed works with it immediately. Part 5 of the
/// #214 stack removes the router in favour of the VARQ pool.
///
/// # No post-deploy readback
///
/// `poolManager` and `metaVifi` are constructor-set immutables. The one free input is the core,
/// guarded below.
///
/// # What an operator types
///
///   make deploy-router-simulate CORE=0x... CHAIN_ID=8453
///   make deploy-router          CORE=0x... CHAIN_ID=8453
///
/// `CORE` is read from the chain or from this chain's committed
/// `broadcast/DeployVifi.s.sol/<chainId>/run-latest.json`. Never from `output/`.
///
/// Libraries: this script never mentions `MetaVifi`'s bytecode, so it carries no link
/// references and forge deploys no libraries for it. `ViFiRouter` links against nothing.
contract DeployRouter is Script {
    struct Deployment {
        ViFiRouter router;
        address metaVifi;
        uint256 chainId;
    }

    string internal constant OUTPUT_DIR = "output/deployments/";

    function run(address metaVifi) public returns (Deployment memory deployment) {
        // The seam guard AGENTS section 7 asks for: the core is operator-supplied, and
        // `ViFiRouter`'s constructor only zero-checks it.
        require(metaVifi.code.length > 0, "metavifi");

        console.log("chain:            %s", block.chainid);
        console.log("signer:           %s", msg.sender);
        console.log("MetaVifi:         %s", metaVifi);
        console.log("PoolManager:      %s", address(MetaVifi(metaVifi).poolManager()));

        vm.startBroadcast(msg.sender);
        ViFiRouter router = Deploy.router(MetaVifi(metaVifi));
        vm.stopBroadcast();

        console.log("ViFiRouter:       %s", address(router));
        console.log("  code size:      %s bytes", address(router).code.length);

        _writeRunReport(metaVifi, address(router));

        deployment = Deployment({router: router, metaVifi: metaVifi, chainId: block.chainid});
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Run report                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Disposable log of the last run for this chain, written unconditionally: `output/`
    /// is gitignored, so a dry-run or failed-send address recorded here misleads nobody.
    /// Deployed addresses are read from the committed `broadcast/` artifact, never from here.
    function _writeRunReport(address metaVifi, address router) internal {
        vm.createDir(OUTPUT_DIR, true);
        string memory path = string.concat(OUTPUT_DIR, "router.chain_", vm.toString(block.chainid), ".json");
        vm.serializeAddress("report", "meta_vifi", metaVifi);
        vm.writeJson(vm.serializeAddress("report", "vifi_router", router), path);
        console.log("report:           %s", path);
    }
}
