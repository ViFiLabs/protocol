// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {MetaVifiFloatStrategy} from "src/vault/MetaVifiFloatStrategy.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice Genesis of a ViFi deployment: the six delegatecalled libraries, the `MetaVifi`
/// singleton, the vpAMM door, the `ViFiFactory` bound to it, `VifiKeeper` (the sole non-swap
/// lock opener, D104) bound to `KEEPER_ROLE`, and the `MetaVifiFloatStrategy` that is the
/// vifiUSDC vault. Everything else chains off the core this prints: `02_EnrollAYC`,
/// `03_CreateCurrency`, in that order.
/// @dev Thin, untested shell: configuration resolution, the pre-broadcast guards and both
/// constructions live in `script/helpers/Deploy.sol`, which the test suite can exercise
/// directly. This contract adds only what cannot run under test — broadcast, logging, and
/// the disposable run report.
///
/// Chain binding lives at the invocation layer: the Makefile recipe pins `--chain-id`, which
/// forge checks against the RPC before running. The rented addresses are this chain's
/// `Deploy.networkConfig`, and `Deploy.checkRentedInfra` refuses a chain whose PoolManager
/// holds no code, which includes a chain with no network config at all.
///
/// The escrow asset goes through `Deploy.resolve`, the rule every chain-varying address
/// follows: where the network maps USDC (Base mainnet) `run(address usdc)` must be passed zero,
/// and where it does not (Base Sepolia, whose float runs over `00_SepoliaMocks`'s
/// `MockUSDC`) it must be passed the asset. Neither side falls back to the other.
///
/// ---
///
/// # LINKED LIBRARIES: THE MECHANISM, AND WHY IT IS THIS ONE
///
/// Since M10 `MetaVifi` is not self-contained. Its impairment waterfall, canon's airlock, its
/// terminal edge, the OTC branch, the VARQ swap legs and the Guarantor doors are `external`
/// functions on six separate libraries, which is what makes them `DELEGATECALL`s into separately
/// deployed code instead of inlined copies: the lever that bought 4,806 B of EIP-170 headroom
/// (`docs/extraction-spike.md`). The price is a link-time address baked into `MetaVifi`'s
/// creation code, in TWENTY-NINE places (read off the artifact's `linkReferences`):
///
///   `AirlockLib`      11 placeholders
///   `WaterfallLib`     6
///   `TerminationLib`   4
///   `GuarantorLib`     4
///   `VARQLib`          2
///   `OtcLib`           2
///
/// and five more inside two libraries themselves: `TerminationLib` reaches `AirlockLib.pullvpAMM`
/// once, and `VARQLib` reaches `OtcLib`'s fills four times for the swaps it runs (D126). So the
/// dependency graph has DEPTH, not just breadth:
///
///   AirlockLib ──┬──────────────────────────► MetaVifi
///                └─► TerminationLib ────────► MetaVifi
///   WaterfallLib ────────────────────────────► MetaVifi
///   OtcLib ──────┬───────────────────────────► MetaVifi
///                └─► VARQLib ────────────────► MetaVifi
///   GuarantorLib ────────────────────────────► MetaVifi
///
/// A contract with unresolved placeholders cannot be `new`ed — the placeholder is `__$...$__`
/// ASCII sitting where an address belongs — so `new MetaVifi(...)` below only compiles at all
/// because something resolves those slots first.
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
/// MEASURED when there were three libraries (`OtcLib`, `VARQLib` and `GuarantorLib` came later
/// and are placed the same way), forge 1.5.1, against anvil forked from Base mainnet,
/// `--broadcast`. First run: EIGHT transactions — `CREATE2` `AirlockLib`, `CREATE2`
/// `WaterfallLib`, `CREATE2` `TerminationLib`, then `CREATE` `MetaVifi`, `CREATE` `ViFiFactory`,
/// `CALL setFactory`, `CREATE` `MetaVifiFloatStrategy`, `CALL setFloatStrategy`. Every
/// placeholder in `MetaVifi`'s deployed runtime held the real addresses at exactly the offsets
/// its artifact's `linkReferences` name, `TerminationLib`'s own runtime held `AirlockLib`'s
/// address at its one offset, and no `__$` placeholder survived anywhere in either — the same
/// property the now-six-library graph above still has.
///
/// **Because it is CREATE2, a library address is a pure function of its bytecode** — the same
/// on every chain, and unchanged by the sender or its nonce. The second run of this script
/// against the same chain broadcast FIVE transactions, not eight: forge saw code already at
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
///   make deploy-vifi-simulate CHAIN_ID=8453              # dry run, no transactions sent
///   make deploy-vifi          CHAIN_ID=8453              # broadcast
///   make deploy-vifi          CHAIN_ID=84532 USDC=0x...  # testnet, over the mock USDC
///
/// which expands to a plain `forge script` with no library flag of any kind:
///
///   forge script script/DeployVifi.s.sol:DeployVifi --sig "run(address)" 0x... \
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
        MetaVifi metaVifi;
        ViFiFactory factory;
        /// @notice The sole non-swap lock opener (D104): genesis, depth, realization and
        /// termination all route through it. Deployed after the factory, whose address its
        /// constructor takes, and bound to `KEEPER_ROLE` in the same broadcast.
        VifiKeeper keeper;
        /// @notice The vifiUSDC vault slot, and it is FILLED — see `_logFloatStrategy`. An
        /// LP deposits into this address; the core sees `putFloat` / `drawFloat`.
        MetaVifiFloatStrategy floatStrategy;
        address owner;
        uint256 chainId;
    }

    /// @dev Keep the resolved inputs in memory for unoptimized coverage builds.
    struct DeploymentParams {
        address owner;
        uint256 rrMax;
        Deploy.NetworkConfig network;
        address usdc;
        VifiGovernance.Appointment appointment;
        VifiGovernance.Delays delays;
        uint32 executionWindow;
        uint256 pauseMax;
        uint256 defendWindow;
        uint256 defendCapBps;
        uint256 maxGamma;
        Deploy.TerminationBounds termination;
    }

    string internal constant CONFIG_PATH = "config.toml";
    string internal constant OUTPUT_DIR = "output/deployments/";

    /// @dev EIP-170's runtime-code ceiling. Logged against, never asserted: `new` cannot
    /// return a contract over it — the EVM rejects the `CREATE` and Solidity reverts — so a
    /// `require` on the deployed size is a branch no deploy can reach. The committed
    /// bytecode-size snapshots are the real gate (AGENTS section 11).
    uint256 internal constant EIP170_LIMIT = 24_576;

    function run(address usdc_) public returns (Deployment memory deployment) {
        DeploymentParams memory params = _resolve(usdc_);

        // Every guard runs BEFORE the broadcast, because every one of them guards an input
        // that is free at the invocation layer rather than one a constructor rejects.
        //
        // The sender check is the load-bearing one. The signer no longer becomes the core's
        // `deployer` — the core asks `VifiGovernance` instead — but every wiring call this script
        // sends is STRUCTURAL and once-only: `bindMetaVifi`, `bindFactory`, `setFactory` and
        // `setFloatStrategy`. A deploy signed by the wrong keystore account therefore produces a
        // protocol nobody can finish wiring and nothing can re-point.
        require(msg.sender == params.owner, "script broadcaster is not owner");

        // And the signer must be the address the role table calls ADMIN — not the Owner. Every
        // call above is the Admin's; the Owner holds no door on the core. They are two keys in two
        // sections and nothing but this line holds them together: an appointment that named a
        // Safe while the deploy ran from an operator EOA would broadcast, deploy, and then revert
        // on the first binder — after `new MetaVifi` had already burned the governance address
        // into an immutable with no `setAuthority` to repoint it.
        require(msg.sender == params.appointment.admin, "script broadcaster is not governance admin");
        Deploy.checkRentedInfra();
        Deploy.checkYearnSingleton();
        Deploy.checkLibraryLinks();

        console.log("chain:            %s", block.chainid);
        console.log("signer:           %s", params.owner);
        console.log("RR^max (WAD):     %s", params.rrMax);
        console.log("USDC:             %s", params.usdc);
        console.log("PoolManager:      %s", params.network.poolManager);
        console.log("Yearn singleton:  %s", Addresses.YEARN_TOKENIZED_STRATEGY);
        _logLibraries();

        // Explicit sender: the keystore account passed via `--account`, never a raw key.
        vm.startBroadcast(params.owner);
        // Governance first: the core takes its address as a constructor immutable and there is
        // no `setAuthority`, so the order is a constraint rather than a preference.
        // Seated with the signing key in all five roles, not with `appointment`. Every binder
        // below is the Admin's, so the deploy key must hold `ADMIN_ROLE` while the script runs;
        // `sweepRoles` at the end of the broadcast moves the whole table to `appointment`.
        VifiGovernance governance =
            Deploy.governance(Deploy.soloAppointment(params.owner), params.delays, params.executionWindow);
        MetaVifi metaVifi = Deploy.metaVifi(
            params.rrMax,
            params.usdc,
            address(governance),
            params.pauseMax,
            params.defendWindow,
            params.defendCapBps,
            params.termination
        );
        // The vpAMM door (D108) is mined with the core's address, so it comes after the core and
        // before the factory, which takes it. Forge routes the salted create through the CREATE2
        // proxy inside a broadcast, so the mine names that deployer.
        (, uint256 doorSalt) =
            Deploy.minevpAMMHook(Addresses.CREATE2_PROXY, params.network.poolManager, address(metaVifi), 0);
        address door = address(Deploy.vpammHook(params.network.poolManager, address(metaVifi), bytes32(doorSalt)));
        ViFiFactory factory = Deploy.factory(metaVifi, params.maxGamma, door);
        // The role table, before any gated call. Until it is written every gated selector sits
        // at AccessManager's `ADMIN_ROLE` default, so the binders below would still work (the
        // signer IS the Admin) but the Curator, Allocator and Guardian would reach nothing.
        Deploy.bindGovernance(governance, metaVifi, factory);
        Deploy.bindFactory(metaVifi, factory);
        // The lock opener (D104), after the factory: its constructor reads both `meta.governance()`
        // and `meta.poolManager()` off the core and takes the factory directly, so it cannot exist
        // earlier. `bindKeeper` grants `KEEPER_ROLE` and maps its gated entries (D112) in the same
        // broadcast — the same one-shot-binder reasoning as `bindFactory`.
        VifiKeeper keeper = Deploy.keeper(metaVifi, factory);
        Deploy.bindKeeper(governance, keeper);
        // The float layer, in the same broadcast for the same reason the factory binding is:
        // `setFloatStrategy` is Admin-gated and one-shot, and the strategy cannot be a
        // constructor argument to the core because its own constructor takes the core.
        MetaVifiFloatStrategy floatStrategy = Deploy.floatStrategy(metaVifi);
        Deploy.bindFloatStrategy(metaVifi, floatStrategy);
        // LAST, and inside the same broadcast. Everything above is Admin-gated, so the handoff
        // cannot run earlier; and it must not run later, because a deploy that ended with the
        // signing key still seated would leave a single EOA holding Admin over the protocol.
        Deploy.sweepRoles(governance, params.appointment, params.delays, params.owner);
        vm.stopBroadcast();

        console.log("MetaVifi:         %s", address(metaVifi));
        console.log("  code size:      %s bytes", address(metaVifi).code.length);
        console.log("  EIP-170 margin: %s bytes", EIP170_LIMIT - address(metaVifi).code.length);
        console.log("ViFiFactory:      %s", address(factory));
        console.log("  code size:      %s bytes", address(factory).code.length);
        console.log("VifiKeeper:       %s", address(keeper));
        console.log("  code size:      %s bytes", address(keeper).code.length);
        _logFloatStrategy(floatStrategy);

        _writeRunReport(address(metaVifi), address(factory), address(keeper), address(floatStrategy));

        deployment = Deployment({
            metaVifi: metaVifi,
            factory: factory,
            keeper: keeper,
            floatStrategy: floatStrategy,
            owner: params.owner,
            chainId: block.chainid
        });
    }

    function _resolve(address usdc_) internal view returns (DeploymentParams memory params) {
        string memory config = vm.readFile(CONFIG_PATH);
        params.owner = Deploy.resolveOwner(config);
        params.rrMax = Deploy.resolveRrMax(config);
        params.network = Deploy.networkConfig(block.chainid);
        params.usdc = Deploy.resolve(params.network.usdc, usdc_, "usdc");
        params.appointment = Deploy.resolveGovernance(config);
        params.delays = Deploy.resolveDelays(config);
        params.executionWindow = Deploy.resolveExecutionWindow(config);
        params.pauseMax = Deploy.resolvePauseMax(config);
        params.defendWindow = Deploy.resolveDefendWindow(config);
        params.defendCapBps = Deploy.resolveDefendCapBps(config);
        params.maxGamma = Deploy.resolveMaxGamma(config);
        params.termination = Deploy.resolveTermination(config);
    }

    /// @dev The six library addresses forge resolved, read back off this script's own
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
        console.log("VARQLib:          %s", Deploy.varqLib());
        console.log("OtcLib:           %s", Deploy.otcLib());
        console.log("GuarantorLib:     %s", Deploy.guarantorLib());
        console.log("CoreLib:          (not deployed - internal, inlined into its callers)");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                vifiUSDC - the float vault                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The LP-facing vault, deployed and bound above. **This function used to report
    /// its absence; the layer is no longer absent.**
    /// @dev `MetaVifiFloatStrategy` IS `vifiUSDC`. There is no separate vault contract still
    /// to come and none is missing: the LP-facing vault is deliberately
    /// **rented from Yearn** rather than built as a first-party ERC-7540 — an async vault is
    /// the one component nobody deploys for us — so the whole first-party half is this strategy, a
    /// Yearn `BaseStrategy` whose deposit is `MetaVifi.putFloat`, whose withdrawal is
    /// `drawFloat` and whose report is `navL()`. Every vault-facing entry point an LP
    /// or an allocator touches — `deposit`, `withdraw`, `maxWithdraw`, `report`, the ERC-20
    /// share surface — reaches it through its fallback, `DELEGATECALL`ed to Yearn's
    /// `TokenizedStrategy` singleton, so it is not on this contract's own ABI. The address
    /// printed here is the one an LP deposits into.
    /// @dev WHAT UNBLOCKED IT WAS A PIN, NOT A PATCH. `BaseStrategy` carries no logic
    /// of its own and delegatecalls a HARDCODED `tokenizedStrategyAddress`, so that address
    /// IS the strategy's implementation — a `constant` compiled into the bytecode, settable
    /// by no constructor, setter or override. This repo pinned `lib/tokenized-strategy` to a
    /// commit on Yearn's MASTER branch, where the constant is a Foundry test placeholder
    /// (`0x2e234DAe75C793f67A35089C9d99245E1C58470b`, which holds no code on Base), and a
    /// delegatecall to a codeless address SUCCEEDS with empty returndata — so a strategy
    /// built from that pin would have deployed, bound, passed `setFloatStrategy` and then
    /// answered nothing forever with no revert to say so. Yearn's RELEASE TAGS bake in the
    /// singleton deployed for that release; the submodule is pinned to `v3.0.4`, whose
    /// `BaseStrategy.sol:100` hardcodes `Addresses.YEARN_TOKENIZED_STRATEGY` —
    /// `apiVersion()` "3.0.4", `FACTORY()` == `Addresses.YEARN_FACTORY`, the same Yearn
    /// deployment on Base. Nothing is etched and nothing of Yearn's is ours to maintain.
    /// @dev THE THREE GUARDS THAT PIN IT, and which failure each one owns.
    /// `Deploy.checkYearnSingleton` refuses a CHAIN where that singleton holds no code, one
    /// frame before the broadcast. `test/FloatStrategy.t.sol` reads
    /// `tokenizedStrategyAddress()` off the DEPLOYED strategy and compares it to the same
    /// constant, which is what fires on a careless re-pin regardless of chain state. And the
    /// tag itself is what makes the pin durable: `v3.0.4` is correct upstream, so there is
    /// no local edit for `git submodule update` to revert.
    /// @dev THE YEARN ROLES NEEDED NO CONFIG KEYS, which is the one open item from this
    /// function's previous text that resolved by inspection rather than by work.
    /// `BaseStrategy`'s constructor initializes management, keeper and the performance-fee
    /// recipient to `msg.sender` — inside this broadcast, `[owner].address` — so they are
    /// already the key that owns every one-shot binder on the core. Re-pointing them is a
    /// management call on the deployed strategy, an interaction rather than a deploy input.
    function _logFloatStrategy(MetaVifiFloatStrategy strategy) internal view {
        console.log("vifiUSDC:         %s", address(strategy));
        console.log("  (MetaVifiFloatStrategy - the 4626 an LP deposits into)");
        console.log("  code size:      %s bytes", address(strategy).code.length);
        console.log("  singleton:      %s", Addresses.YEARN_TOKENIZED_STRATEGY);
        console.log("  bound to core:  setFloatStrategy called in this broadcast");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Run report                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Disposable log of the last run for this chain, written unconditionally: `output/`
    /// is gitignored, so a dry-run or failed-send address recorded here misleads nobody.
    /// Deployed addresses are read from the committed `broadcast/` artifact, never from here.
    function _writeRunReport(address metaVifi, address factory, address keeper, address floatStrategy) internal {
        vm.createDir(OUTPUT_DIR, true);
        string memory path = string.concat(OUTPUT_DIR, "vifi.chain_", vm.toString(block.chainid), ".json");
        vm.serializeAddress("report", "meta_vifi", metaVifi);
        vm.serializeAddress("report", "vifi_factory", factory);
        vm.serializeAddress("report", "vifi_keeper", keeper);
        vm.serializeAddress("report", "airlock_lib", Deploy.airlockLib());
        vm.serializeAddress("report", "waterfall_lib", Deploy.waterfallLib());
        vm.serializeAddress("report", "termination_lib", Deploy.terminationLib());
        vm.serializeAddress("report", "varq_lib", Deploy.varqLib());
        vm.serializeAddress("report", "otc_lib", Deploy.otcLib());
        vm.serializeAddress("report", "guarantor_lib", Deploy.guarantorLib());
        vm.writeJson(vm.serializeAddress("report", "vifi_usdc", floatStrategy), path);
        console.log("report:           %s", path);
    }
}
