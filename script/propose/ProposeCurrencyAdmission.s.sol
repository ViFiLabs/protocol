// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice Checks one currency's admission and writes the Curator Safe batch.
/// @dev The two hooks already exist. This script sends no transaction and can run again with
/// the same hook addresses when the float, Issuer approval, or governance state changes.
/// The proposal simulates every call as the configured Curator Safe before writing the batch.
/// The Issuer's stake and seed permit comes from `sign-issuer-permit`'s file for this currency and chain,
/// and is checked against these exact params before anything is written.
/// An immediate Curator receives one direct batch. A delayed Curator receives schedule and
/// execute batches for the same Safe; the execute batch keeps admission atomic.
contract ProposeCurrencyAdmission is ScriptUtils {
    struct Context {
        VifiKeeper keeper;
        MetaVifi metaVifi;
        VifiGovernance governance;
        OracleGate gate;
        address curator;
        string toml;
        Deploy.ZkOracleParams oracle;
        DataTypes.RateProofRequestParams request;
        ViFiFactory.CurrencyParams params;
        VifiKeeper.IssuerPermit permit;
        uint256 seed;
        string stamp;
    }

    function run(
        address keeper,
        string memory currencyConfigPath,
        address ssammHook,
        address varqHook,
        uint256 ssammSalt,
        uint256 varqSalt,
        string memory sourceCommit
    ) external returns (SafeBatch.Call[] memory calls) {
        Context memory c = _context(keeper, currencyConfigPath);
        c.params.ssammHook = ssammHook;
        c.params.varqHook = varqHook;
        _checkPrerequisites(c, ssammSalt, varqSalt);
        _logCurrency(c, currencyConfigPath);

        c.permit = _readIssuerPermit(_issuerPermitPath(c.params.currencyName));
        calls = Deploy.admissionCalls(c.gate, c.keeper, c.oracle, c.request, c.params, c.permit);
        uint32 delay = Deploy.curatorDelay(c.governance, c.curator, calls);
        Deploy.checkIssuerPermit(c.keeper, c.params, c.oracle.genesisRate, c.permit, c.seed, delay);
        _simulateCuratorBatch(c.governance, c.curator, calls, delay);
        console.log("simulated as the Curator: all %s calls succeed", calls.length);
        bytes32 configHash = keccak256(abi.encode(_config(), c.toml));
        // In the batch description, so a signer can tell a regenerated proposal from an older import.
        c.stamp = string.concat(". Source commit ", sourceCommit, ", config hash ", vm.toString(configHash));
        _writeProposal(c, calls, delay);
        console.log("source commit:    %s", sourceCommit);
        console.log("config hash:      %s", vm.toString(configHash));
        _logCalls(c);
        console.log("import it in Safe{Wallet} > Transaction Builder, as %s", c.curator);
    }

    function _context(address keeper, string memory path) internal view returns (Context memory c) {
        _requireCode(keeper, "keeper");
        c.keeper = VifiKeeper(keeper);
        c.metaVifi = c.keeper.metaVifi();
        c.governance = VifiGovernance(c.metaVifi.governance());
        c.curator = Deploy.resolveGovernance(_config(), block.chainid).curator;
        c.toml = _currencyConfig(path);
        c.oracle = Deploy.resolveZkOracle(c.toml);
        (, c.request) = Deploy.resolveProofRequest(c.toml);
        c.params = Deploy.resolveAdmissionCurrency(c.toml, block.chainid, c.metaVifi, address(0), address(0));
        c.gate = OracleGate(c.params.rateSource);
        _requireCode(c.gate.zk(), "oracle zk");
        _requireCode(c.params.rwaFiat, "rwa");
        c.seed = Deploy.seedAmountAtGenesis(c.toml, block.chainid);
    }

    /// @dev Each refusal names the step that fixes it before a batch is written.
    function _checkPrerequisites(Context memory c, uint256 ssammSalt, uint256 varqSalt) internal view {
        Deploy.checkAdmissionHooks(
            c.params.ssammHook,
            c.params.varqHook,
            c.params.ssammA,
            Deploy.resolveCommitmentLock(c.toml),
            ssammSalt,
            varqSalt,
            c.metaVifi
        );
        require(c.gate.rate(c.oracle.currencyId) == 0, "currency already registered on the gate");
        // The gate `registerCurrency` applies is `deployableFloat()`, which is never above `maxDraw()`.
        require(
            c.metaVifi.deployableFloat() >= c.params.provision - GenesisMath.issuerUsdc(c.params.provision),
            "float short of the vault leg: run fund-float"
        );
    }

    function _writeProposal(Context memory c, SafeBatch.Call[] memory calls, uint32 delay) internal {
        string memory name = vm.toLowercase(c.params.currencyName);
        if (delay == 0) {
            string memory path = _writeSafeBatch(
                c.curator,
                string.concat(name, "-admission.curator"),
                string.concat(c.params.currencyName, ": register, bind proof request, create"),
                string.concat("Curator admits a currency in one transaction", c.stamp),
                calls
            );
            console.log("Curator batch: %s", path);
        } else {
            string memory schedulePath = _writeSafeBatch(
                c.curator,
                string.concat(name, "-admission.schedule.curator"),
                string.concat(c.params.currencyName, ": schedule admission"),
                string.concat("Curator schedules the admission calls", c.stamp),
                Deploy.scheduleCalls(c.governance, calls)
            );
            string memory executePath = _writeSafeBatch(
                c.curator,
                string.concat(name, "-admission.execute.curator"),
                string.concat(c.params.currencyName, ": execute admission"),
                string.concat("The same Curator Safe executes admission after the delay", c.stamp),
                Deploy.executeCalls(c.governance, calls)
            );
            console.log("schedule batch: %s", schedulePath);
            console.log("execute batch:  %s", executePath);
            console.log("delay seconds:  %s", delay);
        }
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

    function _logCalls(Context memory c) internal view {
        console.log("chain:            %s", block.chainid);
        console.log("registerCurrency target: %s", address(c.gate));
        console.log("  id: %s", uint256(c.oracle.currencyId));
        console.log("  rate: %s", c.oracle.genesisRate);
        console.log("  band bps: %s", c.oracle.guard.bandBps);
        console.log("  move budget bps: %s", c.oracle.guard.moveBudgetBps);
        console.log("  tauO: %s", c.oracle.guard.tauO);
        console.log("  tauM: %s", c.oracle.guard.tauM);
        console.log("  tauStale: %s", c.oracle.guard.tauStale);
        console.log("bindProofRequest target: %s", address(c.gate));
        console.log("  verifier: %s", c.request.verifier);
        console.log("  prefix: %s", c.request.trustedUrlPrefix);
        console.log("  parameters hash: %s", uint256(c.request.parametersHash));
        console.log("  date format (0 month name, 1 ISO): %s", uint256(uint8(c.request.dateFormat)));
        console.log("  max source age (s): %s", uint256(c.request.maxSourceAge));
        console.log("createCurrency target: %s", address(c.keeper));
        console.log("  name: %s", c.params.currencyName);
        console.log("  rwa: %s", c.params.rwaFiat);
        console.log("  rate source: %s", c.params.rateSource);
        console.log("  issuer: %s", c.params.issuer);
        console.log("  provision: %s", c.params.provision);
        console.log("  premium: %s", c.params.premium);
        console.log("  buffer: %s", c.params.buffer);
        console.log("  gamma: %s", c.params.gamma);
        console.log("  theta min (initial floor, fraction of genesis D): %s", c.params.thetaMin);
        console.log("  alpha bps: %s", c.params.alphaBps);
        console.log("  ssAMM A: %s", c.params.ssammA);
        console.log("  ssAMM fee: %s", c.params.ssammFee);
        console.log("  ssAMM hook: %s", c.params.ssammHook);
        console.log("  VARQ hook: %s", c.params.varqHook);
        console.log("  vpAMM fee: %s", c.params.vpammFee);
        console.log("  vpAMM tick spacing: %s", int256(c.params.vpammTickSpacing));
        console.log("  issuer permit USDC cap: %s", c.permit.usdcAmount);
        console.log("  issuer permit seed cap: %s", c.permit.rwaAmount);
        console.log("  issuer permit nonce: %s", c.permit.nonce);
        console.log("  issuer permit deadline: %s", c.permit.deadline);
    }
}
