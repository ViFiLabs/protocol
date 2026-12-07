// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {stdToml} from "@forge-std/StdToml.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";

/// @notice Writes a Curator Safe proposal to rebind a registered proof request.
/// @dev Sends no transaction. A delayed Curator receives schedule and execute batches.
contract ProposeRebindProofRequest is ScriptUtils {
    using stdToml for string;

    function run(address gate, address governance, string memory currencyConfigPath, string memory sourceCommit)
        external
    {
        _requireCode(gate, "oracle gate");
        _requireCode(governance, "governance");
        address curator = Deploy.resolveGovernance(_config(), block.chainid).curator;
        string memory toml = _currencyConfig(currencyConfigPath);
        (bytes32 currencyId, DataTypes.RateProofRequestParams memory request) = Deploy.resolveProofRequest(toml);
        require(OracleGate(gate).rate(currencyId) != 0, "currency not registered: admit it first");

        SafeBatch.Call[] memory calls = Deploy.proofRequestCall(OracleGate(gate), currencyId, request);
        VifiGovernance gov = VifiGovernance(governance);
        uint32 delay = Deploy.curatorDelay(gov, curator, calls);
        _simulateCuratorBatch(gov, curator, calls, delay);

        string memory name = toml.readString(".currency.currency_name");
        string memory stamp = string.concat(
            ". Source commit ", sourceCommit, ", config hash ", vm.toString(keccak256(abi.encode(_config(), toml)))
        );
        string memory path;
        if (delay == 0) {
            path = _writeSafeBatch(
                curator,
                string.concat(vm.toLowercase(name), "-rebind-proof-request.curator"),
                string.concat(name, ": rebind proof request"),
                string.concat("Curator rebinds the proof request", stamp),
                calls
            );
        } else {
            path = _writeSafeBatch(
                curator,
                string.concat(vm.toLowercase(name), "-rebind-proof-request.schedule.curator"),
                string.concat(name, ": schedule rebind"),
                string.concat("Curator schedules the proof request rebind", stamp),
                Deploy.scheduleCalls(gov, calls)
            );
            string memory executePath = _writeSafeBatch(
                curator,
                string.concat(vm.toLowercase(name), "-rebind-proof-request.execute.curator"),
                string.concat(name, ": execute rebind"),
                string.concat("The same Curator Safe executes the rebind", stamp),
                Deploy.executeCalls(gov, calls)
            );
            console.log("execute:    %s", executePath);
        }
        console.log("OracleZk:   %s", OracleGate(gate).zk());
        console.log("safe:       %s", curator);
        console.log("chain:      %s", block.chainid);
        console.log("target:     %s", gate);
        console.log("function:   OracleGate.bindProofRequest");
        console.log("commit:     %s", sourceCommit);
        console.log("config hash: %s", vm.toString(keccak256(abi.encode(_config(), toml))));
        console.log("currency:   %s", vm.toString(currencyId));
        console.log("verifier:   %s", request.verifier);
        console.log("prefix:     %s", request.trustedUrlPrefix);
        console.log("request:    %s", vm.toString(request.parametersHash));
        console.log("date format (0 month name, 1 ISO): %s", uint256(uint8(request.dateFormat)));
        console.log("max source age (s): %s", uint256(request.maxSourceAge));
        console.log("batch:      %s", path);
    }
}
