// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ERC1967Utils} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Utils.sol";

/// @notice Genesis of a ViFi deployment, in one broadcast: the eight delegatecalled libraries,
/// `VifiGovernance`, the `MetaVifi` singleton, the ssAMM, VARQ and vpAMM logic with a `HookBeacon` each, the
/// vpAMM door, the `ViFiFactory` bound to them,
/// `VifiKeeper` (the sole non-swap lock opener, D104) bound by `setKeeper`, and the `VifiUSDC`
/// share vault bound by `setVault`, and the chain's `OracleGate` with its Curator and Guardian doors mapped.
/// Its last calls sweep every role to `[governance.<chainId>]`. No AYC venue is listed here --
/// that is the Curator Safe's own delayed call, afterward (`ProposeListAdapter`
/// writes the batch). After it, admitting a currency is also the Curator Safe's
/// (`ProposeCurrencyAdmission` writes the batch). There is no router step: swaps go through
/// each currency's VARQ pool (D107).
/// @dev Thin, untested shell: configuration resolution and the whole wiring live in
/// `Deploy.genesis`, which `test/DeployGenesis.t.sol` drives on a fork. This contract adds only
/// what cannot run under test: broadcast, logging, and the disposable run report.
///
/// ANY KEY MAY SIGN. `VifiGovernance` is constructed with the signing key in all five roles, so it
/// passes every binder, and `sweepRoles` hands each role to its configured holder and stands the
/// key down in the same broadcast. The only signer-related guard is on the holders: the Admin,
/// the Owner and the Guardian must hold code (`Deploy.checkGovernanceCode`).
///
/// Chain binding lives at the invocation layer: the Makefile recipe pins `--chain-id`, which
/// forge checks against the RPC before running. The rented addresses are this chain's
/// `Deploy.networkConfig`, and `Deploy.checkRentedInfra` refuses a chain whose PoolManager
/// holds no code, which includes a chain with no network config at all.
///
/// The escrow asset goes through `Deploy.resolve`, the rule every chain-varying address follows:
/// where the network maps one (Base mainnet) its argument must be zero, and where it does not
/// (Base Sepolia, over `PrepareSepoliaMocks`'s `MockUSDC`) it must be passed. Neither side falls
/// back to the other.
///
/// ---
///
/// # Linked libraries
///
/// MetaVifi uses external library calls to keep its runtime within EIP-170. Forge links
/// AycLib, AirlockLib, WaterfallLib, TerminationLib, OtcLib, GuarantorLib, VARQLib, and MintLib.
/// WaterfallLib also links AycLib; AirlockLib links WaterfallLib; TerminationLib links AirlockLib,
/// WaterfallLib, and AycLib; MintLib links OtcLib, VARQLib, and AirlockLib.
///
/// Forge script places unpinned libraries through CREATE2 in dependency order before run().
/// It reuses a library when code already exists at that address. No --libraries flag or
/// libraries config entry is required. Deploy.checkLibraryLinks checks every supplied link
/// for code before broadcast. An incorrect manual link can otherwise deploy a core that
/// calls an address with no code.
///
/// This script must not call createSelectFork. Foundry treats that as multi-chain execution,
/// which is incompatible with automatic library placement. The invocation selects the RPC.
///
/// ## What an operator types
///
///   make deploy-vifi-simulate CHAIN_ID=84532 USDC=0x...  # dry run, nothing sent
///   make deploy-vifi          CHAIN_ID=84532 USDC=0x...  # broadcast
///
/// which expands to a plain `forge script` with no library flag of any kind:
///
///   forge script script/deploy/DeployVifi.s.sol:DeployVifi --sig "run(address)" 0x... \
///     --account deployer --password $PASSWORD --disable-block-gas-limit --slow --delay 100 \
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

    function run(address usdc_) public returns (Deploy.Genesis memory g) {
        Deploy.GenesisParams memory p = _resolve(usdc_);

        // Every guard runs BEFORE the broadcast, and each guards an input that is free at the
        // invocation layer rather than one a constructor rejects.
        Deploy.checkGovernanceCode(p.appointment);
        Deploy.checkDeployerIsNotHolder(p.appointment, msg.sender);
        Deploy.checkRentedInfra();
        Deploy.checkLibraryLinks();

        console.log("chain:            %s", block.chainid);
        console.log("deployer:         %s", msg.sender);
        console.log("RR^max (WAD):     %s", p.rrMax);
        console.log("USDC:             %s", p.usdc);
        _logLibraries();

        // Explicit sender: the keystore account passed via `--account`, never a raw key.
        vm.startBroadcast(msg.sender);
        g = Deploy.genesis(p, msg.sender);
        vm.stopBroadcast();

        _logGenesis(g, p.appointment);
        _writeRunReport(g);
    }

    function _resolve(address usdc_) internal view returns (Deploy.GenesisParams memory p) {
        string memory config = vm.readFile(CONFIG_PATH);
        Deploy.NetworkConfig memory network = Deploy.networkConfig(block.chainid);
        p.usdc = Deploy.resolve(network.usdc, usdc_, "usdc");
        p.rrMax = Deploy.resolveRrMax(config);
        p.appointment = Deploy.resolveGovernance(config, block.chainid);
        // p.delays stays zero: genesis grants every role at delay 0 and the Owner sets the Curator's delay on
        // the role afterwards (make propose-set-role-delays).
        p.executionWindow = Deploy.resolveExecutionWindow(config);
        p.pauseMax = Deploy.resolvePauseMax(config);
        p.upgradeDelay = Deploy.resolveUpgradeDelay(config, block.chainid);
        p.defendWindow = Deploy.resolveDefendWindow(config);
        p.defendCapBps = Deploy.resolveDefendCapBps(config);
        p.maxGamma = Deploy.resolveMaxGamma(config);
        p.termination = Deploy.resolveTermination(config);
        p.ramp = Deploy.resolveRamp(config);
        (p.cooldown, p.epochLength) = Deploy.vaultEpochs(config);
        (p.entryBps, p.exitBps, p.mgmtBps, p.perfBps) = Deploy.vaultFees(config);
    }

    function _logGenesis(Deploy.Genesis memory g, VifiGovernance.Appointment memory a) internal view {
        console.log("VifiGovernance:   %s", address(g.governance));
        address implementation =
            address(uint160(uint256(vm.load(address(g.metaVifi), ERC1967Utils.IMPLEMENTATION_SLOT))));
        console.log("MetaVifi (proxy): %s", address(g.metaVifi));
        console.log("  implementation: %s", implementation);
        console.log("  code size:      %s bytes", implementation.code.length);
        console.log("  EIP-170 margin: %s bytes", EIP170_LIMIT - implementation.code.length);
        console.log("UpgradeTimelock:  %s", address(g.upgradeTimelock));
        console.log("  delay:          %s seconds", g.upgradeTimelock.getMinDelay());
        console.log("ssAMM beacon:     %s", address(g.ssammBeacon));
        console.log("  logic:          %s", g.ssammBeacon.implementation());
        console.log("VARQ beacon:      %s", address(g.varqBeacon));
        console.log("  logic:          %s", g.varqBeacon.implementation());
        console.log("vpAMM beacon:     %s", address(g.vpammBeacon));
        console.log("  logic:          %s", g.vpammBeacon.implementation());
        console.log("vpAMM door:       %s", g.door);
        console.log("ViFiFactory:      %s", address(g.factory));
        console.log("VifiKeeper:       %s", address(g.keeper));
        _logVault(g.vault);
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
        console.log("AycLib:           %s", Deploy.aycLib());
        console.log("AirlockLib:       %s", Deploy.airlockLib());
        console.log("WaterfallLib:     %s", Deploy.waterfallLib());
        console.log("TerminationLib:   %s", Deploy.terminationLib());
        console.log("OtcLib:           %s", Deploy.otcLib());
        console.log("GuarantorLib:     %s", Deploy.guarantorLib());
        console.log("VARQLib:          %s", Deploy.varqLib());
        console.log("MintLib:          %s", Deploy.mintLib());
        console.log("CoreLib:          (not deployed - internal, inlined into its callers)");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                vifiUSDC - the share vault                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The LP-facing vault, deployed and bound above.
    /// @dev `vifiUSDC` IS A FIRST-PARTY CONTRACT. The LP vault was once rented from Yearn -- a
    /// `BaseStrategy` whose deposit was `MetaVifi.putFloat`, whose withdrawal was `drawFloat`
    /// and whose report was `navL()`, with the whole ERC-4626 share surface reached by
    /// `DELEGATECALL` to Yearn's `TokenizedStrategy` singleton and therefore absent from its own
    /// ABI. An asynchronous vault was the one component nobody deploys for us, so the rented one
    /// stood in until it was built.
    /// @dev WHAT CHANGED IS THE REDEMPTION LEG, and it is why the rental could not simply
    /// continue. Yearn's vault withdraws SYNCHRONOUSLY, bounded by whatever float happens to be
    /// deliverable; canon's Definition 12 batches redemptions into epochs, fixes the quantity at
    /// a cutoff, and discovers the price at fulfilment. That is not a configuration of the
    /// rented shape, it is a different machine -- and a request-time price is precisely the
    /// bank-run subsidy the epoch machine exists to prevent.
    /// @dev WHAT THE MIGRATION GAVE UP, recorded because it is easy to lose: Yearn's stored
    /// `totalAssets` made deposit-time mark manipulation impossible rather than merely guarded,
    /// and its keeper-gated report with a ten-day profit unlock meant no single observation
    /// could step the share price. `vifiUSDC` reads NAV live with no gate (ruled 2026-09-27):
    /// a bracket is priced by `gamma` on both VARQ legs and the entry and exit fees instead. The
    /// address printed here is the one an LP deposits into.
    function _logVault(VifiUSDC vifiUsdc) internal view {
        (,, address logic) = vifiUsdc.upgradeId();
        console.log("vifiUSDC (proxy): %s", address(vifiUsdc));
        console.log("  (the ERC-7540 share vault an LP deposits into)");
        console.log("  implementation: %s", logic);
        console.log("  code size:      %s bytes", logic.code.length);
        console.log("  EIP-170 margin: %s bytes", EIP170_LIMIT - logic.code.length);
        console.log("  bound to core:  setVault called in this broadcast");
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
        vm.serializeAddress("report", "ssamm_beacon", address(g.ssammBeacon));
        vm.serializeAddress("report", "ssamm_logic", g.ssammBeacon.implementation());
        vm.serializeAddress("report", "varq_beacon", address(g.varqBeacon));
        vm.serializeAddress("report", "varq_logic", g.varqBeacon.implementation());
        vm.serializeAddress("report", "vpamm_beacon", address(g.vpammBeacon));
        vm.serializeAddress("report", "vpamm_logic", g.vpammBeacon.implementation());
        vm.serializeAddress("report", "vpamm_door", g.door);
        vm.serializeAddress("report", "vifi_factory", address(g.factory));
        vm.serializeAddress("report", "vifi_keeper", address(g.keeper));
        vm.serializeAddress("report", "oracle_gate", address(g.oracleGate));
        vm.serializeAddress("report", "oracle_zk", g.oracleGate.zk());
        vm.serializeAddress("report", "ayc_lib", Deploy.aycLib());
        vm.serializeAddress("report", "airlock_lib", Deploy.airlockLib());
        vm.serializeAddress("report", "waterfall_lib", Deploy.waterfallLib());
        vm.serializeAddress("report", "termination_lib", Deploy.terminationLib());
        vm.serializeAddress("report", "otc_lib", Deploy.otcLib());
        vm.serializeAddress("report", "guarantor_lib", Deploy.guarantorLib());
        vm.serializeAddress("report", "varq_lib", Deploy.varqLib());
        vm.serializeAddress("report", "mint_lib", Deploy.mintLib());
        vm.writeJson(vm.serializeAddress("report", "vifi_usdc", address(g.vault)), path);
        console.log("report:           %s", path);
    }
}
