// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";

/// @notice Checks a listed AYC venue and writes the Curator Safe batch that raises its gas caps.
/// @dev This script sends no transaction. The simulation runs `raiseAdapterGasCaps` as the configured
/// Curator Safe, so a lower cap, a cap above the compiled maximum, or a venue set that would not fit one
/// transaction stops the run before any batch is written. Batch shapes match `ProposeListAdapter`.
contract ProposeRaiseAdapterGasCaps is ScriptUtils {
    function run(address core, address adapter, uint256 readGas, uint256 writeGas) external {
        _requireCode(core, "core");
        MetaVifi meta = MetaVifi(core);
        VifiGovernance gov = VifiGovernance(address(meta.governance()));
        address curator = Deploy.resolveGovernance(_config(), block.chainid).curator;

        SafeBatch.Call[] memory calls = Deploy.raiseAdapterGasCapsCall(meta, adapter, readGas, writeGas);
        uint32 delay = Deploy.curatorDelay(gov, curator, calls);
        _simulateCuratorBatch(gov, curator, calls, delay);
        console.log("simulated as the Curator: raiseAdapterGasCaps succeeds");

        string memory fileStem = string.concat("raise-adapter-gas-caps.", vm.toLowercase(vm.toString(adapter)));
        string memory path;
        if (delay == 0) {
            path = _writeSafeBatch(
                curator,
                string.concat(fileStem, ".curator"),
                "Raise AYC venue gas caps",
                "Curator raises one venue gas caps",
                calls
            );
        } else {
            path = _writeSafeBatch(
                curator,
                string.concat(fileStem, ".schedule.curator"),
                "Schedule AYC venue gas cap raise",
                "Curator schedules the venue gas cap raise",
                Deploy.scheduleCalls(gov, calls)
            );
            string memory executePath = _writeSafeBatch(
                curator,
                string.concat(fileStem, ".execute.curator"),
                "Execute AYC venue gas cap raise",
                "The same Curator Safe executes the gas cap raise after the delay",
                Deploy.executeCalls(gov, calls)
            );
            console.log("execute batch:  %s", executePath);
        }
        console.log("safe:           %s", curator);
        console.log("chain:          %s", block.chainid);
        console.log("MetaVifi:       %s", core);
        console.log("venue:          %s", adapter);
        console.log("read gas:       %s", readGas);
        console.log("write gas:      %s", writeGas);
        console.log("delay seconds:  %s", delay);
        console.log("batch:          %s", path);
    }
}
