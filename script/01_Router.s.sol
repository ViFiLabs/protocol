// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice Deploys `ViFiRouter` against an existing core and binds it, step 1 of 3 after
/// `DeployVifi`.
/// @dev Thin, untested shell: both constructions and the binding live in
/// `script/helpers/Deploy.sol`. This contract adds broadcast, logging and the run report.
///
/// # WHY `setRouter` IS IN THIS SCRIPT AND NOT A FOLLOW-UP
///
/// It is `onlyDeployer` and one-shot (`src/MetaVifi.sol:582`, `RouterAlreadySet` /
/// `ZeroRouter`), and the deployer is whichever key signed `new MetaVifi` in `DeployVifi`. The
/// same `--account` therefore has to run this script, and `require(msg.sender == owner)`
/// against `config.toml` is what holds it to that. The router is the ONLY address that may
/// mint or exit, since `expansion` and `contraction` are `onlyRouter`, so a run that deploys
/// the router and stops has left the protocol with no door.
///
/// # NOTHING ELSE IS WIRED, AND THAT IS THE CORE'S OWN SHAPE
///
/// `expansion` and `contraction` approve the router inside each call
/// (`src/MetaVifi.sol:650`, `:774`), one currency at a time, so no per-currency setup follows
/// this script and a currency created before the router existed works immediately.
///
/// # No post-deploy readback
///
/// `poolManager` and `metaVifi` are constructor-set immutables and `setRouter` reverts rather
/// than no-ops, so nothing a readback could catch is left. The free inputs are the core
/// (guarded below) and the sender (guarded against config).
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

    string internal constant CONFIG_PATH = "config.toml";
    string internal constant OUTPUT_DIR = "output/deployments/";

    function run(address metaVifi) public returns (Deployment memory deployment) {
        address owner = Deploy.resolveOwner(vm.readFile(CONFIG_PATH));

        // `setRouter` is `onlyDeployer` on whichever key signed `new MetaVifi`, so a run signed
        // by anyone else deploys a router that can never be bound, and the router is not
        // re-pointable either. Refused before the first transaction.
        require(msg.sender == owner, "script broadcaster is not owner");
        // The seam guard AGENTS section 7 asks for: the core is operator-supplied, and
        // `ViFiRouter`'s constructor only zero-checks it.
        require(metaVifi.code.length > 0, "metavifi");

        console.log("chain:            %s", block.chainid);
        console.log("owner / deployer: %s", owner);
        console.log("MetaVifi:         %s", metaVifi);
        console.log("PoolManager:      %s", address(MetaVifi(metaVifi).poolManager()));

        vm.startBroadcast(owner);
        ViFiRouter router = Deploy.router(MetaVifi(metaVifi));
        Deploy.bindRouter(MetaVifi(metaVifi), router);
        vm.stopBroadcast();

        console.log("ViFiRouter:       %s", address(router));
        console.log("  code size:      %s bytes", address(router).code.length);
        console.log("  bound to core:  setRouter called in this broadcast - one-shot, forever");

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
