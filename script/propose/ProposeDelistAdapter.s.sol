// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";

/// @notice Checks a listed AYC venue and writes the Curator Safe batch that delists it.
/// @dev This script sends no transaction. The simulation runs `delistAdapter` as the configured
/// Curator Safe, so a venue that still holds principal, a watermark or value, or whose valuation
/// read fails, stops the run before any batch is written. Batch shapes match `ProposeListAdapter`.
contract ProposeDelistAdapter is ScriptUtils {
    function run(address core, address adapter) external {
        _requireCode(core, "core");
        MetaVifi meta = MetaVifi(core);
        VifiGovernance gov = VifiGovernance(address(meta.governance()));
        address curator = Deploy.resolveGovernance(_config(), block.chainid).curator;

        SafeBatch.Call[] memory calls = Deploy.delistAdapterCall(meta, adapter);
        uint32 delay = Deploy.curatorDelay(gov, curator, calls);
        _simulateCuratorBatch(gov, curator, calls, delay);
        console.log("simulated as the Curator: delistAdapter succeeds");

        string memory fileStem = string.concat("delist-adapter.", vm.toLowercase(vm.toString(adapter)));
        string memory path;
        if (delay == 0) {
            path = _writeSafeBatch(
                curator, string.concat(fileStem, ".curator"), "Delist AYC venue", "Curator delists one AYC venue", calls
            );
        } else {
            path = _writeSafeBatch(
                curator,
                string.concat(fileStem, ".schedule.curator"),
                "Schedule AYC venue delisting",
                "Curator schedules the venue delisting",
                Deploy.scheduleCalls(gov, calls)
            );
            string memory executePath = _writeSafeBatch(
                curator,
                string.concat(fileStem, ".execute.curator"),
                "Execute AYC venue delisting",
                "The same Curator Safe executes the delisting after the delay",
                Deploy.executeCalls(gov, calls)
            );
            console.log("execute batch:  %s", executePath);
        }
        console.log("safe:           %s", curator);
        console.log("chain:          %s", block.chainid);
        console.log("MetaVifi:       %s", core);
        console.log("venue:          %s", adapter);
        console.log("delay seconds:  %s", delay);
        console.log("batch:          %s", path);
    }
}
