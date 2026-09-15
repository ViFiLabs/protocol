// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";

/// @notice **SKELETON — `run()` reverts `NotImplemented`.** Deploys `ViFiRouter` against an
/// existing core and binds it, step 1 of 3 after `DeployVifi`.
///
/// # What this will do, in order
///
/// 1. Guard the operator-supplied `metaVifi`: `require(metaVifi.code.length > 0, "metaVifi")`.
///    `ViFiRouter`'s constructor only zero-checks its `metaVifi_` argument (`ViFiRouter.sol:98`,
///    `ZeroMetaVifi`), so a typo'd-but-nonzero address binds a router to nothing and the router
///    is not re-pointable. This is the seam guard AGENTS section 7 asks for, and the reason
///    the core chains in as an argument rather than being re-derived.
/// 2. `new ViFiRouter(Addresses.poolManager(), metaVifi)`. The PoolManager is the rented
///    chain-resolved view, the same one `MetaVifi` holds — `checkRentedInfra` covers it.
/// 3. `MetaVifi(metaVifi).setRouter(address(router))`, inside the same broadcast.
/// 4. Print both addresses and write the `output/` run report.
///
/// # Why `setRouter` must be in this script and not a follow-up
///
/// It is `onlyDeployer` and one-shot (`MetaVifi.sol:590`, `RouterAlreadySet` / `ZeroRouter`),
/// and the deployer is whichever key signed `new MetaVifi` in `DeployVifi`. The same
/// `--account` therefore has to run this script, and `require(msg.sender == owner)` against
/// `config.toml` is what holds it to that. The router is the ONLY address that may mint
/// claims against escrow, so a run that deploys the router and stops has bound the protocol
/// to nothing and cannot be repaired.
///
/// # No post-deploy readback
///
/// `poolManager` and `metaVifi` are constructor-set immutables and `setRouter` reverts rather
/// than no-ops, so there is nothing a readback could catch. The free inputs are `metaVifi`
/// (guarded in step 1) and the sender (guarded against config).
///
/// # Config keys and arguments
///
/// - `config.toml` `[owner].address` — the sender this must be signed by. No new keys.
/// - `run(address metaVifi)` — the core's address, read from the chain or from this chain's
///   committed `broadcast/DeployVifi.s.sol/<chainId>/run-latest.json`. Never from `output/`.
///
/// # What an operator will type
///
///   make deploy-router CORE=0x... CHAIN_ID=8453
///
/// Libraries: this script never mentions `MetaVifi`'s bytecode, so it carries no link
/// references and forge deploys no libraries for it. `ViFiRouter` links against nothing.
contract DeployRouter is Script {
    /// @dev Thrown by the skeleton entry point. Not in `src/utils/Errors.sol`: scripts are
    /// not protocol surface, and this error exists only until the body is written.
    error NotImplemented();

    struct Deployment {
        ViFiRouter router;
        address metaVifi;
        uint256 chainId;
    }

    function run(address metaVifi) public pure returns (Deployment memory) {
        console.log("01_Router: not implemented (core %s)", metaVifi);
        revert NotImplemented();
    }
}
