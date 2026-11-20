// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {stdToml} from "@forge-std/StdToml.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";

/// @notice Simulates an oracle guard retune and writes its Curator Safe proposal.
contract ProposeRetuneOracleGuard is ScriptUtils {
    using stdToml for string;

    function run(address gate, address governance, string memory currencyConfigPath, string memory sourceCommit)
        external
    {
        _requireCode(gate, "oracle gate");
        _requireCode(governance, "governance");
        string memory config = _config();
        string memory toml = _currencyConfig(currencyConfigPath);
        address curator = Deploy.resolveGovernance(config, block.chainid).curator;
        SafeBatch.Call[] memory calls = Deploy.oracleGuardCall(OracleGate(gate), toml);
        VifiGovernance gov = VifiGovernance(governance);
        uint32 delay = Deploy.curatorDelay(gov, curator, calls);
        _simulateCuratorBatch(gov, curator, calls, delay);

        string memory name = toml.readString(".currency.currency_name");
        string memory stem = string.concat(vm.toLowercase(name), "-retune-oracle-guard");
        string memory stamp = string.concat(
            ". Source commit ", sourceCommit, ", config hash ", vm.toString(keccak256(abi.encode(config, toml)))
        );
        if (delay == 0) {
            console.log(
                "batch: %s",
                _writeSafeBatch(
                    curator,
                    string.concat(stem, ".curator"),
                    string.concat(name, " oracle guard retune"),
                    string.concat("Curator retunes the oracle guard", stamp),
                    calls
                )
            );
        } else {
            console.log(
                "schedule: %s",
                _writeSafeBatch(
                    curator,
                    string.concat(stem, ".schedule.curator"),
                    string.concat(name, " oracle guard schedule"),
                    string.concat("Curator schedules the oracle guard retune", stamp),
                    Deploy.scheduleCalls(gov, calls)
                )
            );
            console.log(
                "execute: %s",
                _writeSafeBatch(
                    curator,
                    string.concat(stem, ".execute.curator"),
                    string.concat(name, " oracle guard execution"),
                    string.concat("Curator executes the oracle guard retune", stamp),
                    Deploy.executeCalls(gov, calls)
                )
            );
        }
    }
}
