// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice Genesis of a ViFi deployment: the three delegatecalled libraries, the `MetaVifi`
/// singleton, and the `ViFiFactory` bound to it. Everything else chains off the core this
/// prints — `01_Router`, `02_EnrollAYC`, `03_CreateCurrency`, in that order.
/// @dev Thin, untested shell: configuration resolution, the pre-broadcast guards and both
/// constructions live in `script/helpers/Deploy.sol`, which the test suite can exercise
/// directly. This contract adds only what cannot run under test — broadcast, logging, and
/// the disposable run report.
///
/// Chain binding lives at the invocation layer: the Makefile recipe pins `--chain-id`, which
/// forge checks against the RPC before running. The script is chain-agnostic and reads
/// `block.chainid` only to name the run report. The rented addresses it deploys against are
/// a Base MAINNET table (`src/Addresses.sol`), and `Deploy.checkRentedInfra` is what refuses
/// any chain where they hold no code rather than letting the deploy succeed and the protocol
/// revert on a user's first swap.
///
/// ---
///
/// # LINKED LIBRARIES: THE MECHANISM, AND WHY IT IS THIS ONE
///
/// Since M10 `MetaVifi` is not self-contained. Its impairment waterfall, canon's airlock and
/// its terminal edge are `external` functions on three separate libraries, which is what
/// makes them `DELEGATECALL`s into separately deployed code instead of inlined copies — the
/// lever that bought 4,806 B of EIP-170 headroom (`docs/extraction-spike.md`). The price is
/// a link-time address baked into `MetaVifi`'s creation code, in ELEVEN places:
///
///   `AirlockLib`      7 placeholders
///   `WaterfallLib`    3
///   `TerminationLib`  1
///
/// and one more inside `TerminationLib` itself, which reaches `AirlockLib.pullVpamm`. So the
/// dependency graph has DEPTH, not just breadth:
///
///   AirlockLib ──┬──────────────────────────► MetaVifi
///   WaterfallLib ┼──────────────────────────► MetaVifi
///                └─► TerminationLib ────────► MetaVifi
///
/// A contract with unresolved placeholders cannot be `new`ed — the placeholder is `__$...$__`
/// ASCII sitting where an address belongs — so `new MetaVifi(...)` below only compiles at all
/// because something resolves those eleven slots first.
///
/// **The mechanism is `forge script`'s automatic library predeployment, and it needs no
/// operator flag.** Before running `run()`, forge links every contract in the script's build:
/// for each library not pinned in config it computes a **CREATE2** address — salt zero,
/// through the deterministic-deployment proxy at `Addresses.CREATE2_PROXY` — patches that
/// address into the dependents, and prepends the library deployments to the broadcast as
/// their own transactions. It resolves the graph in dependency order, so `AirlockLib` is
/// placed before `TerminationLib` is patched, and `TerminationLib` before `MetaVifi` is
/// patched.
///
/// MEASURED, forge 1.5.1, against anvil, `--broadcast`. First run: SIX transactions —
/// `CREATE2` `AirlockLib`, `CREATE2` `WaterfallLib`, `CREATE2` `TerminationLib`, then
/// `CREATE` `MetaVifi`, `CREATE` `ViFiFactory`, `CALL setFactory`. All eleven placeholders in
/// `MetaVifi`'s deployed runtime hold the three real addresses at exactly the offsets its
/// artifact's `linkReferences` name, `TerminationLib`'s own runtime holds `AirlockLib`'s
/// address at its one offset, and no `__$` placeholder survives anywhere in either.
///
/// **Because it is CREATE2, a library address is a pure function of its bytecode** — the same
/// on every chain, and unchanged by the sender or its nonce. The second run of this script
/// against the same chain broadcast THREE transactions, not six: forge saw code already at
/// all three addresses and reused them. So there is no first-deploy/second-deploy split to
/// manage and no flag to remember on a redeploy. The one prerequisite is that the CREATE2
/// proxy exist on the target chain; it is live and byte-identical on Base
/// (`docs/sepolia-recon.md` row 11), and forge deploys it if it is absent.
///
/// ## Why the alternatives were not used
///
/// - **`libraries = [...]` in `foundry.toml`** — that key pins ALREADY-DEPLOYED addresses.
///   They do not exist before the first deploy, so there is nothing truthful to write there
///   on a fresh chain, and a wrong value would not fail: it would link, deploy, and leave
///   `MetaVifi` `DELEGATECALL`ing an address with no code — which succeeds with empty
///   returndata rather than reverting. `foundry.toml` says this at the top of the file and
///   there is deliberately no such key in it.
/// - **`--libraries` on the script invocation** — identical objection, one layer out, and the
///   CREATE2 determinism above removes the one case for it (reusing libraries on a redeploy,
///   which now happens by itself). It is measurably a hazard: pinning
///   `AirlockLib:0x...dEaD` makes this script revert `airlocklib` from
///   `Deploy.checkLibraryLinks`, which is the failure mode that guard exists for.
/// - **`forge create`, four invocations, addresses pasted between them** — this works, and
///   it is the sequence recorded in `foundry.toml` as having been run against anvil when the
///   libraries landed. It is not what a deploy should use: it writes no `broadcast/` artifact
///   (so there is no committed record of what was deployed, AGENTS section 7), it runs none
///   of the pre-broadcast guards below, and it makes an operator hand-copy four addresses in
///   an order where getting it wrong links silently.
/// - **A two-phase script** — unnecessary. There is nothing to sequence: forge resolves the
///   whole graph before `run()` executes.
///
/// ## The one thing that breaks it
///
/// Automatic library deployment is incompatible with multi-chain execution, and forge treats
/// an in-script `createSelectFork` as exactly that. This script therefore never forks (AGENTS
/// section 7 states the rule; this is the contract it protects). If a future revision needs a
/// fork, it needs `--libraries` and already-deployed libraries with it.
///
/// ## What an operator types
///
///   make deploy-vifi-simulate CHAIN_ID=8453    # dry run, no transactions sent
///   make deploy-vifi          CHAIN_ID=8453    # broadcast
///
/// which expands to a plain `forge script` with no library flag of any kind:
///
///   forge script script/DeployVifi.s.sol:DeployVifi \
///     --account vifi --password $PASSWORD --disable-block-gas-limit --slow --delay 100 \
///     --rpc-url $RPC_BASE --chain-id 8453 --broadcast
///
/// A GREEN TEST SUITE PROVES NONE OF THIS. Foundry auto-links for `forge test` too, so the
/// suite would be green against a linking path that a real deploy gets wrong. What proves it
/// is a `--broadcast` run and then reading the three addresses back out of the DEPLOYED
/// runtime code at the offsets the artifact's `linkReferences` name — which is what the
/// measurement above is. The simulate recipe is the cheap rehearsal;
/// `Deploy.checkLibraryLinks` is what fires on the real chain.
contract DeployVifi is Script {
    /// @notice What the deploy produced. Returned rich so a test can assert on it.
    struct Deployment {
        MetaVifi core;
        ViFiFactory factory;
        /// @notice ALWAYS `address(0)` — see `_reportVifiUsdc`. The slot is declared so the
        /// gap is visible in the return value and the run report, not hidden by omission.
        address vifiUsdc;
        address owner;
        uint256 chainId;
    }

    string internal constant CONFIG_PATH = "config.toml";
    string internal constant OUTPUT_DIR = "output/deployments/";

    /// @dev EIP-170's runtime-code ceiling. Logged against, never asserted: `new` cannot
    /// return a contract over it — the EVM rejects the `CREATE` and Solidity reverts — so a
    /// `require` on the deployed size is a branch no deploy can reach. The committed
    /// bytecode-size snapshots are the real gate (AGENTS section 11).
    uint256 internal constant EIP170_LIMIT = 24_576;

    function run() public returns (Deployment memory deployment) {
        string memory config = vm.readFile(CONFIG_PATH);
        address owner = Deploy.resolveOwner(config);
        uint256 rrMax = Deploy.resolveRrMax(config);

        // Every guard runs BEFORE the broadcast, because every one of them guards an input
        // that is free at the invocation layer rather than one a constructor rejects.
        //
        // The sender check is the load-bearing one. `msg.sender` becomes the core's
        // `deployer`, which is the sole address that may ever call setFloatStrategy /
        // setFactory / setRouter / setAdapter — each of them once, permanently. A deploy
        // signed by the wrong keystore account produces a protocol nobody can finish wiring
        // and nothing can re-point, so it is refused here rather than discovered at
        // `02_EnrollAYC`.
        require(msg.sender == owner, "sender");
        Deploy.checkRentedInfra();
        Deploy.checkLibraryLinks();

        console.log("chain:            %s", block.chainid);
        console.log("owner / deployer: %s", owner);
        console.log("RR^max (WAD):     %s", rrMax);
        console.log("USDC:             %s", Addresses.USDC);
        console.log("PoolManager:      %s", Addresses.POOL_MANAGER);
        console.log("PositionManager:  %s", Addresses.POSITION_MANAGER);
        _logLibraries();

        // Explicit sender: the keystore account passed via `--account`, never a raw key.
        vm.startBroadcast(owner);
        MetaVifi core = Deploy.core(rrMax);
        ViFiFactory factory = Deploy.factory(core);
        Deploy.bindFactory(core, factory);
        vm.stopBroadcast();

        console.log("MetaVifi:         %s", address(core));
        console.log("  code size:      %s bytes", address(core).code.length);
        console.log("  EIP-170 margin: %s bytes", EIP170_LIMIT - address(core).code.length);
        console.log("ViFiFactory:      %s", address(factory));
        console.log("  code size:      %s bytes", address(factory).code.length);
        _reportVifiUsdc();

        _writeRunReport(address(core), address(factory));

        deployment =
            Deployment({core: core, factory: factory, vifiUsdc: address(0), owner: owner, chainId: block.chainid});
    }

    /// @dev The three library addresses forge resolved, read back off this script's own
    /// linked bytecode rather than recomputed. Printed because a verification run
    /// (`forge verify-contract`) has to be told them, and because they are the values to
    /// check `MetaVifi`'s deployed runtime against at the offsets its artifact's
    /// `linkReferences` name — the only way to confirm the link actually landed. NOT printed
    /// so they can be fed back in as `--libraries`: being CREATE2 addresses, a redeploy
    /// finds them by itself.
    function _logLibraries() internal pure {
        console.log("--- linked libraries (deployed by forge, ahead of this script) ---");
        console.log("AirlockLib:       %s", Deploy.airlockLib());
        console.log("WaterfallLib:     %s", Deploy.waterfallLib());
        console.log("TerminationLib:   %s", Deploy.terminationLib());
        console.log("CoreLib:          (not deployed - internal, inlined into its callers)");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   vifiUSDC - UNIMPLEMENTED                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The LP-facing vault slot. **It is deliberately not deployed, and this
    /// function is the whole of it.**
    /// @dev THERE IS NO `vifiUSDC` CONTRACT IN `src/`. The only occurrence of the name in
    /// first-party code is a docblock quoting canon's access invariant
    /// (`src/MetaVifi.sol:886`, `core-maths.md:423`: "vifiUSDC redeems from `A_U` only").
    /// Nothing here invents one.
    /// @dev WHAT THE DESIGN SAYS SHOULD FILL THIS SLOT. D25 (`DESIGN-custody.md:33`) keeps
    /// `vifiUSDC` a **4626 float vault rented from Yearn** rather than an ERC-7540 async
    /// vault — "an async vault is the one component nobody deploys for us". The first-party
    /// half of that already exists: `src/MetaVifiFloatStrategy.sol` is a Yearn
    /// `BaseStrategy` over `MetaVifi.putFloat`/`drawFloat`, valued at `navL()` per D26, and
    /// `MetaVifi.setFloatStrategy` is the one-shot binder waiting for it.
    /// @dev WHY IT STILL CANNOT BE DEPLOYED TO BASE, and this is a hard blocker rather than
    /// unwritten code. Yearn's `BaseStrategy` delegatecalls a HARDCODED singleton —
    /// `tokenizedStrategyAddress = 0x2e234DAe75C793f67A35089C9d99245E1C58470b`
    /// (`lib/tokenized-strategy/src/BaseStrategy.sol:112`) — which is the deterministic
    /// nonce-2 CREATE address of a Foundry test contract, not a deployment on any chain. It
    /// holds no code on Base. The suite works only because
    /// `test/TokenizedStrategyBootstrap.sol` **etches** a freshly built `TokenizedStrategy`
    /// onto that address, and a `vm.etch` has no on-chain equivalent. Deploying
    /// `MetaVifiFloatStrategy` as-is would produce a vault whose entire ERC-4626 surface
    /// (`deposit`, `withdraw`, `report`, `totalAssets`) delegatecalls a codeless address —
    /// which SUCCEEDS with empty returndata rather than reverting, so it would answer
    /// nothing, forever, with no failure to say so.
    /// @dev SO WHAT WOULD HAVE TO EXIST, in order: (1) the address of a real Yearn
    /// `TokenizedStrategy` singleton on Base, pinned in `src/Addresses.sol` with the
    /// `apiVersion()` it answers as its evidence, and the `lib/tokenized-strategy` submodule
    /// re-pinned to the revision whose `tokenizedStrategyAddress` IS that address; (2) a
    /// `Deploy.floatStrategy(MetaVifi)` arm plus a `code.length` guard on that singleton at
    /// the seam — the one guard that turns the silent-empty-returndata failure above into a
    /// refusal; (3) `Deploy.bindFloatStrategy`, calling the one-shot
    /// `MetaVifi.setFloatStrategy` inside this same broadcast, since it is `onlyDeployer`;
    /// (4) the Yearn management/keeper roles the vault needs, which are operator addresses
    /// and therefore `config.toml` keys that do not exist yet.
    /// @dev Reported rather than reverted: `DeployVifi` is a working script with a named
    /// gap, not a blocked one. The gap is printed on every run and carried as
    /// `Deployment.vifiUsdc == address(0)` so a caller cannot mistake it for deployed.
    function _reportVifiUsdc() internal pure {
        console.log("vifiUSDC:         NOT DEPLOYED - the vault layer is unbuilt");
        console.log("  MetaVifi.setFloatStrategy is left unbound and still open to the deployer");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Run report                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Disposable log of the last run for this chain, written unconditionally: `output/`
    /// is gitignored, so a dry-run or failed-send address recorded here misleads nobody.
    /// Deployed addresses are read from the committed `broadcast/` artifact, never from here.
    function _writeRunReport(address core, address factory) internal {
        vm.createDir(OUTPUT_DIR, true);
        string memory path = string.concat(OUTPUT_DIR, "vifi.chain_", vm.toString(block.chainid), ".json");
        vm.serializeAddress("report", "meta_vifi", core);
        vm.serializeAddress("report", "vifi_factory", factory);
        vm.serializeAddress("report", "airlock_lib", Deploy.airlockLib());
        vm.serializeAddress("report", "waterfall_lib", Deploy.waterfallLib());
        vm.serializeAddress("report", "termination_lib", Deploy.terminationLib());
        vm.writeJson(vm.serializeAddress("report", "vifi_usdc", address(0)), path);
        console.log("report:           %s", path);
    }
}
