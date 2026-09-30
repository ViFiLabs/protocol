// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {VmSafe} from "@forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice Prepares one currency's admission for the Curator Safe: deploys its two hooks, checks
/// every prerequisite, simulates the Curator's batch, and writes it as a Transaction Builder file.
/// @dev Thin shell: the batch is `Deploy.admissionCalls`, which `test/CurrencyAdmission.t.sol`
/// executes as the Curator on a fork for every shipped currency file.
///
/// # Who does what
///
/// The deployer broadcasts only what is permissionless: the ssAMM hook (at the file's
/// `commitment_lock`, `tau`, D117) and the VARQ hook (D107), both through the CREATE2 proxy. The
/// admission itself is the Curator's, relayed as
/// `output/safe/<chainId>/<currency>-register-bind-create.curator.json`
/// for the Safe to import, review and execute as ONE transaction:
///
/// 1. `OracleGate.registerCurrency` at the file's `genesis_rate` and guard;
/// 2. `OracleGate.bindProofRequest` with the file's request;
/// 3. `VifiKeeper.createCurrency`, which registers the currency, opens its three pools, mints the
///    vpAMM position, draws the provision from the float and seeds the Issuer's genesis Guarantor
///    shares (D104, D109, D116).
///
/// One transaction means no staleness race between registration and creation, and a seed that is
/// known exactly when this runs: no proof can publish before the request is bound, so creation
/// reads `genesis_rate`.
///
/// # What it refuses, before any hook is deployed
///
/// A Curator the direct batch cannot run as (not a member, or on a delay); a currency the gate
/// already knows; a float short of the provision (run `fund-float`); an Issuer allowance short of
/// the seed (run `approve-issuer`); a `rwa` with no code. After the hooks are deployed the batch is
/// run as the Curator against the resulting state, so a call that would revert for the Safe
/// reverts here first.
///
/// # The hooks are mined, against the CREATE2 proxy
///
/// A v4 hook's permissions ARE the bottom 14 bits of its address, so each hook exists only at a
/// CREATE2 salt found by search, and since each binds ONE `PoolKey` every currency needs its own.
/// The mine hashes the exact constructor arguments and the deployer that really sends the create,
/// which in a broadcast is `Addresses.CREATE2_PROXY` (forge sends a salted `new` as a plain CREATE
/// from the signer). The mine skips occupied addresses, so a re-run deploys fresh hooks and writes
/// a new batch that supersedes the old one; only one can ever execute, since the id is refused on
/// reuse. Nothing asserts the hook landed on its mined address: `BaseHook`'s constructor refuses
/// any address that does not encode its permissions.
///
/// # Where the addresses this does not print end up
///
/// The FT, RT and pools are created when the Safe executes, not here. `MetaVifi.currency(id)`
/// answers all of them on-chain, including `vpammKey`, the key of the position the core holds
/// directly (D109).
///
/// # What an operator types
///
///   make prepare-currency-simulate CURRENCY=ttd KEEPER=0x... ORACLE_GATE=0x... CHAIN_ID=84532
///   make prepare-currency          CURRENCY=ttd KEEPER=0x... ORACLE_GATE=0x... CHAIN_ID=84532
///
/// Only a broadcast run's batch is imported. The simulate twin deploys nothing, so its batch names
/// hooks that do not exist; it is written to `<currency>-register-bind-create.curator.simulate.json`,
/// beside the real one
/// and never over it.
contract PrepareCurrency is ScriptUtils {
    struct Context {
        VifiKeeper keeper;
        MetaVifi core;
        VifiGovernance governance;
        OracleGate gate;
        address curator;
        string toml;
        Deploy.ZkOracleParams oracle;
        DataTypes.RateProofRequestParams request;
        ViFiFactory.CurrencyParams params;
        uint256 seed;
    }

    function run(address keeper, string memory currencyConfigPath, address gate)
        external
        returns (SafeBatch.Call[] memory calls)
    {
        Context memory c = _context(keeper, currencyConfigPath, gate);
        _checkPrerequisites(c);
        _logCurrency(c, currencyConfigPath);

        vm.startBroadcast(msg.sender);
        _deployHooks(c);
        vm.stopBroadcast();

        calls = Deploy.admissionCalls(c.gate, c.keeper, c.oracle, c.request, c.params);
        _simulateAsCurator(c.curator, calls);

        // A run without `--broadcast` deployed no hooks, so its batch names addresses that hold no
        // code. It is written beside the real one, never over it: a simulate run after a broadcast
        // must not replace the batch the Safe is about to import.
        // Named for the currency and what the batch does, so a signer reading the Safe queue sees
        // "TTD: register, bind proof request, create" rather than a bare MultiSend.
        string memory suffix = vm.isContext(VmSafe.ForgeContext.ScriptBroadcast) ? ".curator" : ".curator.simulate";
        string memory path = _writeSafeBatch(
            c.curator,
            string.concat(vm.toLowercase(c.params.currencyName), "-register-bind-create", suffix),
            string.concat(c.params.currencyName, ": register, bind proof request, create"),
            string.concat(
                "Curator admits ",
                c.params.currencyName,
                ": OracleGate.registerCurrency, OracleGate.bindProofRequest, VifiKeeper.createCurrency"
            ),
            calls
        );
        console.log("Curator batch:    %s", path);
        console.log("import it in Safe{Wallet} > Transaction Builder, as %s", c.curator);
    }

    function _context(address keeper, string memory path, address gate) internal view returns (Context memory c) {
        _requireCode(keeper, "keeper");
        _requireCode(gate, "oracle gate");
        c.keeper = VifiKeeper(keeper);
        c.core = c.keeper.metaVifi();
        c.governance = VifiGovernance(c.core.governance());
        c.gate = OracleGate(gate);
        _requireCode(c.gate.zk(), "oracle zk");
        c.curator = Deploy.resolveGovernance(_config(), block.chainid).curator;
        c.toml = _currencyConfig(path);
        c.oracle = Deploy.resolveZkOracle(c.toml);
        (, c.request) = Deploy.resolveProofRequest(c.toml);
        c.params = Deploy.resolveCurrency(c.toml, block.chainid, gate, address(0), address(0));
        _requireCode(c.params.rwaFiat, "rwa");
        c.seed = Deploy.seedAmountAtGenesis(c.toml, block.chainid);
    }

    /// @dev Each refusal names the step that fixes it, before any hook is deployed.
    function _checkPrerequisites(Context memory c) internal view {
        Deploy.checkCuratorImmediate(c.governance, c.curator);
        require(c.gate.rate(c.oracle.currencyId) == 0, "currency already registered on the gate");
        require(c.core.maxDraw() >= c.params.provision, "float short of provision: run fund-float");
        require(
            IERC20(c.params.rwaFiat).allowance(c.params.issuer, address(c.keeper)) >= c.seed,
            "issuer approval: run approve-issuer"
        );
    }

    /// @dev Both mined against the CREATE2 proxy, which is who sends the create in a broadcast.
    /// `c.params` is a memory reference, so the admission calls built after this see both hooks.
    function _deployHooks(Context memory c) internal {
        uint256 tau = Deploy.resolveCommitmentLock(c.toml);
        (, uint256 ssammSalt) = Deploy.minessAMMHook(Addresses.CREATE2_PROXY, c.params.ssammA, tau, 0);
        c.params.ssammHook = address(Deploy.ssammHookViaProxy(c.params.ssammA, tau, bytes32(ssammSalt)));
        address pm = address(c.core.poolManager());
        address usdc = address(c.core.usdc());
        (, uint256 varqSalt) = Deploy.mineVARQHook(Addresses.CREATE2_PROXY, pm, address(c.core), usdc, 0);
        c.params.varqHook = address(Deploy.varqHookViaProxy(pm, address(c.core), usdc, bytes32(varqSalt)));
        console.log("ssAMMHook:        %s", c.params.ssammHook);
        console.log("  tau (seconds):  %s", tau);
        console.log("VARQHook:         %s", c.params.varqHook);
    }

    /// @dev The batch, run as the Curator against the state the broadcast left. The broadcast is
    /// closed, so nothing here is sent; a revert is bubbled with its own reason.
    function _simulateAsCurator(address curator, SafeBatch.Call[] memory calls) internal {
        for (uint256 i = 0; i < calls.length; i++) {
            vm.prank(curator);
            (bool ok, bytes memory ret) = calls[i].to.call{value: calls[i].value}(calls[i].data);
            if (!ok) {
                assembly ("memory-safe") {
                    revert(add(ret, 0x20), mload(ret))
                }
            }
        }
        console.log("simulated as the Curator: all %s calls succeed", calls.length);
    }

    function _logCurrency(Context memory c, string memory path) internal pure {
        console.log("--- resolved from %s ---", path);
        console.log("currency:         %s", c.params.currencyName);
        console.log("issuer:           %s", c.params.issuer);
        console.log("rwa:              %s", c.params.rwaFiat);
        console.log("genesis O_R:      %s", c.oracle.genesisRate);
        console.log("premium I_R:      %s", c.params.premium);
        console.log("provision (6dp):  %s", c.params.provision);
        console.log("seed rwa (raw):   %s", c.seed);
        console.log("curator safe:     %s", c.curator);
    }
}
