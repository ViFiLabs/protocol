// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifiFloatStrategy} from "src/vault/MetaVifiFloatStrategy.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice Genesis of a ViFi deployment, in one broadcast: the six delegatecalled libraries,
/// `VifiGovernance`, the `MetaVifi` singleton, the vpAMM door, the `ViFiFactory` bound to it,
/// `VifiKeeper` (the sole non-swap lock opener, D104) bound by `setKeeper`, the
/// `MetaVifiFloatStrategy` that is the vifiUSDC vault, the AYC venue bound by `setAdapter`, and the
/// chain's `OracleGate` with its Curator doors mapped. Its last calls sweep every role to
/// `[governance.<chainId>]`. After it, admitting a currency is the Curator Safe's
/// (`ProposeCurrencyAdmission` writes the batch). There is no router step: swaps go through each
/// currency's VARQ pool (D107).
/// @dev Thin, untested shell: configuration resolution and the whole wiring live in
/// `Deploy.genesis`, which `test/DeployGenesis.t.sol` drives on a fork. This contract adds only
/// what cannot run under test: broadcast, logging, and the disposable run report.
///
/// ANY KEY MAY SIGN. `VifiGovernance` is constructed with the signing key in all five roles, so it
/// passes every binder, and `sweepRoles` hands each role to its configured holder and stands the
/// key down in the same broadcast. The only signer-related guard is on the holders: the Admin and
/// the Owner must hold code (`Deploy.checkGovernanceCode`).
///
/// Chain binding lives at the invocation layer: the Makefile recipe pins `--chain-id`, which
/// forge checks against the RPC before running. The rented addresses are this chain's
/// `Deploy.networkConfig`, and `Deploy.checkRentedInfra` refuses a chain whose PoolManager
/// holds no code, which includes a chain with no network config at all.
///
/// The escrow asset and the AYC vault go through `Deploy.resolve`, the rule every chain-varying
/// address follows: where the network maps one (Base mainnet) its argument must be zero, and where
/// it does not (Base Sepolia, over `PrepareSepoliaMocks`'s `MockUSDC` and `MockERC4626`) it must be
/// passed. Neither side falls back to the other.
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
/// and one more inside `TerminationLib` itself, which reaches `AirlockLib.pullvpAMM`. So the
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
/// MEASURED, forge 1.5.1, against anvil forked from Base mainnet, `--broadcast`. First run:
/// EIGHT transactions — `CREATE2` `AirlockLib`, `CREATE2` `WaterfallLib`, `CREATE2`
/// `TerminationLib`, then `CREATE` `MetaVifi`, `CREATE` `ViFiFactory`, `CALL setFactory`,
/// `CREATE` `MetaVifiFloatStrategy`, `CALL setFloatStrategy`. All eleven placeholders in
/// `MetaVifi`'s deployed runtime hold the three real addresses at exactly the offsets its
/// artifact's `linkReferences` name, `TerminationLib`'s own runtime holds `AirlockLib`'s
/// address at its one offset, and no `__$` placeholder survives anywhere in either.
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
///   make deploy-vifi-simulate CHAIN_ID=84532 USDC=0x... VAULT=0x...  # dry run, nothing sent
///   make deploy-vifi          CHAIN_ID=84532 USDC=0x... VAULT=0x...  # broadcast
///
/// which expands to a plain `forge script` with no library flag of any kind:
///
///   forge script script/deploy/DeployVifi.s.sol:DeployVifi --sig "run(address,address)" 0x... 0x... \
///     --account vifi --password $PASSWORD --disable-block-gas-limit --slow --delay 100 \
///     --rpc-url $RPC_BASE_SEPOLIA --chain-id 84532 --broadcast
///
/// A GREEN TEST SUITE PROVES NONE OF THIS. Foundry auto-links for `forge test` too, so the
/// suite would be green against a linking path that a real deploy gets wrong. What proves it
/// is a `--broadcast` run and then reading the three addresses back out of the DEPLOYED
/// runtime code at the offsets the artifact's `linkReferences` name — which is what the
/// measurement above is. The simulate recipe is the cheap rehearsal;
/// `Deploy.checkLibraryLinks` is what fires on the real chain.
contract DeployVifi is Script {
    string internal constant CONFIG_PATH = "config.toml";
    string internal constant OUTPUT_DIR = "output/deployments/";

    /// @dev EIP-170's runtime-code ceiling. Logged against, never asserted: `new` cannot
    /// return a contract over it — the EVM rejects the `CREATE` and Solidity reverts — so a
    /// `require` on the deployed size is a branch no deploy can reach. The committed
    /// bytecode-size snapshots are the real gate (AGENTS section 11).
    uint256 internal constant EIP170_LIMIT = 24_576;

    function run(address usdc_, address vault_) public returns (Deploy.Genesis memory g) {
        Deploy.GenesisParams memory p = _resolve(usdc_, vault_);

        // Every guard runs BEFORE the broadcast, and each guards an input that is free at the
        // invocation layer rather than one a constructor rejects.
        Deploy.checkGovernanceCode(p.appointment);
        Deploy.checkDeployerIsNotHolder(p.appointment, msg.sender);
        Deploy.checkRentedInfra();
        Deploy.checkYearnSingleton();
        Deploy.checkLibraryLinks();

        console.log("chain:            %s", block.chainid);
        console.log("deployer:         %s", msg.sender);
        console.log("RR^max (WAD):     %s", p.rrMax);
        console.log("USDC:             %s", p.usdc);
        console.log("AYC vault:        %s", p.aycVault);
        console.log("Yearn singleton:  %s", Addresses.YEARN_TOKENIZED_STRATEGY);
        _logLibraries();

        // Explicit sender: the keystore account passed via `--account`, never a raw key.
        vm.startBroadcast(msg.sender);
        g = Deploy.genesis(p, msg.sender);
        vm.stopBroadcast();

        _logGenesis(g, p.appointment);
        _writeRunReport(g);
    }

    function _resolve(address usdc_, address vault_) internal view returns (Deploy.GenesisParams memory p) {
        string memory config = vm.readFile(CONFIG_PATH);
        Deploy.NetworkConfig memory network = Deploy.networkConfig(block.chainid);
        p.usdc = Deploy.resolve(network.usdc, usdc_, "usdc");
        p.aycVault = Deploy.resolve(network.aycVault, vault_, "vault");
        p.rrMax = Deploy.resolveRrMax(config);
        p.appointment = Deploy.resolveGovernance(config, block.chainid);
        p.delays = Deploy.resolveDelays(config, block.chainid);
        p.executionWindow = Deploy.resolveExecutionWindow(config);
        p.pauseMax = Deploy.resolvePauseMax(config);
        p.defendWindow = Deploy.resolveDefendWindow(config);
        p.defendCapBps = Deploy.resolveDefendCapBps(config);
        p.maxGamma = Deploy.resolveMaxGamma(config);
        p.termination = Deploy.resolveTermination(config);
        p.maxGainBps = Deploy.resolveMaxGainBps(config);
    }

    function _logGenesis(Deploy.Genesis memory g, VifiGovernance.Appointment memory a) internal view {
        console.log("VifiGovernance:   %s", address(g.governance));
        console.log("MetaVifi:         %s", address(g.metaVifi));
        console.log("  code size:      %s bytes", address(g.metaVifi).code.length);
        console.log("  EIP-170 margin: %s bytes", EIP170_LIMIT - address(g.metaVifi).code.length);
        console.log("vpAMM door:       %s", g.door);
        console.log("ViFiFactory:      %s", address(g.factory));
        console.log("VifiKeeper:       %s", address(g.keeper));
        _logFloatStrategy(g.floatStrategy);
        console.log("ERC4626Adapter:   %s", address(g.adapter));
        console.log("  bound to core:  setAdapter called in this broadcast - ONE venue, forever");
        console.log("OracleGate:       %s", address(g.oracleGate));
        console.log("OracleZk:         %s", g.oracleGate.zk());
        console.log("--- every role swept to [governance.%s] ---", block.chainid);
        console.log("admin:            %s", a.admin);
        console.log("owner:            %s", a.owner);
        console.log("curator:          %s", a.curator);
        console.log("allocator:        %s", a.allocator);
        console.log("guardian:         %s", a.guardian);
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
        console.log("OtcLib:           %s", Deploy.otcLib());
        console.log("GuarantorLib:     %s", Deploy.guarantorLib());
        console.log("VARQLib:          %s", Deploy.varqLib());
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
    /// @dev THE YEARN ROLES LAND ON THE DEPLOY KEY. `BaseStrategy`'s constructor initializes
    /// management, keeper and the performance-fee recipient to `msg.sender`, and `sweepRoles` does
    /// not move them: the Yearn cut is being replaced wholesale, and this vault with it.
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
    function _writeRunReport(Deploy.Genesis memory g) internal {
        vm.createDir(OUTPUT_DIR, true);
        string memory path = string.concat(OUTPUT_DIR, "vifi.chain_", vm.toString(block.chainid), ".json");
        vm.serializeAddress("report", "vifi_governance", address(g.governance));
        vm.serializeAddress("report", "meta_vifi", address(g.metaVifi));
        vm.serializeAddress("report", "vpamm_door", g.door);
        vm.serializeAddress("report", "vifi_factory", address(g.factory));
        vm.serializeAddress("report", "vifi_keeper", address(g.keeper));
        vm.serializeAddress("report", "ayc_adapter", address(g.adapter));
        vm.serializeAddress("report", "oracle_gate", address(g.oracleGate));
        vm.serializeAddress("report", "oracle_zk", g.oracleGate.zk());
        vm.serializeAddress("report", "airlock_lib", Deploy.airlockLib());
        vm.serializeAddress("report", "waterfall_lib", Deploy.waterfallLib());
        vm.serializeAddress("report", "termination_lib", Deploy.terminationLib());
        vm.serializeAddress("report", "otc_lib", Deploy.otcLib());
        vm.serializeAddress("report", "guarantor_lib", Deploy.guarantorLib());
        vm.serializeAddress("report", "varq_lib", Deploy.varqLib());
        vm.writeJson(vm.serializeAddress("report", "vifi_usdc", address(g.floatStrategy)), path);
        console.log("report:           %s", path);
    }
}
