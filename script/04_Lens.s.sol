// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice Deploys `ViFiLens` bound to an existing core, step 7 of the
/// runbook: the read layer the frontend and the tests consume.
/// @dev Thin, untested shell: the construction lives in
/// `script/helpers/Deploy.sol`. This contract adds broadcast, logging and the
/// run report.
///
/// # NO CORE-SIDE BINDING, AND NO OWNER GATE
///
/// Unlike the router and the adapter, nothing binds the lens to the core: it
/// holds no allowance, takes no role, and `MetaVifi` declares no `setLens`.
/// The deployer key is therefore free - any account may run this - and a
/// redeploy supersedes the old lens with no core change, which is the
/// replaceability the interface states. There is also no post-deploy
/// readback to speak of: the one live read below (`float()`) IS the
/// self-test, because it reverts on a core that does not publish `aU()` and
/// cannot fail on a correctly bound one.
///
/// # The chain question (#145)
///
/// The lens has no chain-keyed dependency to resolve, so there is no wrong
/// chain to refuse outright: a lens deployed on anvil or anywhere else
/// decodes exactly the core address it was given. The only free input is the
/// core, and the guard below refuses a codeless one BEFORE the broadcast -
/// which is what #145's unsupported-chain refusal collapses to on this path:
/// a wrong chain cannot misresolve anything the lens reads, and a wrong core
/// is refused here.
///
/// # What an operator types
///
///   make deploy-lens-simulate CORE=0x... CHAIN_ID=84532
///   make deploy-lens          CORE=0x... CHAIN_ID=84532
///
/// `CORE` is read from the chain or from this chain's committed
/// `broadcast/DeployVifi.s.sol/<chainId>/run-latest.json`. Never from `output/`.
contract DeployLens is Script {
    struct Deployment {
        ViFiLens lens;
        address metaVifi;
        uint256 chainId;
    }

    string internal constant OUTPUT_DIR = "output/deployments/";

    function run(address metaVifi) public returns (Deployment memory deployment) {
        // The seam guard AGENTS section 7 asks for: the core is
        // operator-supplied, and `ViFiLensStorage`'s constructor only
        // zero-checks it. A codeless address deploys clean and answers
        // nothing, so this is the one check that can fire.
        require(metaVifi.code.length > 0, "metavifi");

        console.log("chain:      %s", block.chainid);
        console.log("MetaVifi:   %s", metaVifi);

        vm.startBroadcast(msg.sender);
        ViFiLens lens = Deploy.lens(MetaVifi(metaVifi));
        vm.stopBroadcast();

        // The live decode: on a correctly bound lens this prints the core's
        // real float, and on a misbound core the call itself reverts before
        // any require could.
        console.log("ViFiLens:   %s", address(lens));
        console.log("  code size: %s bytes", address(lens).code.length);
        console.log("  version:   %s", lens.version());
        console.log("  float():   %s [USDC 6 dp]", lens.float());

        _writeRunReport(metaVifi, address(lens));

        deployment = Deployment({lens: lens, metaVifi: metaVifi, chainId: block.chainid});
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Run report                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Disposable log of the last run for this chain, written
    /// unconditionally: `output/` is gitignored, so a dry-run or failed-send
    /// address recorded here misleads nobody. Deployed addresses are read
    /// from the committed `broadcast/` artifact, never from here.
    function _writeRunReport(address metaVifi, address lens) internal {
        vm.createDir(OUTPUT_DIR, true);
        string memory path = string.concat(OUTPUT_DIR, "vifi_lens.chain_", vm.toString(block.chainid), ".json");
        vm.serializeAddress("report", "meta_vifi", metaVifi);
        vm.writeJson(vm.serializeAddress("report", "vifi_lens", lens), path);
        console.log("report:     %s", path);
    }
}
