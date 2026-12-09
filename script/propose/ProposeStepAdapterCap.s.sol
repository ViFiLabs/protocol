// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {AYC_KEEP_EXPOSURE_CAP, AYC_KEEP_GAS_CAP} from "src/interfaces/core/IAYCRegistry.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";

/// @notice Checks a listed AYC venue and writes the Curator Safe batch that moves its exposure cap, raises its
/// gas caps, or both.
/// @dev This script sends no transaction. The simulation runs `stepAdapterCap` as the configured
/// Curator Safe, so a raise outside the ramp (too soon, too large, above the ceiling, or on a closed
/// venue), a lower or out-of-range gas cap, a venue set that would not fit one transaction, or a call that
/// changes nothing stops the run before any batch is written. Pass `AYC_KEEP_EXPOSURE_CAP` as `newCap` to leave
/// the exposure cap, and zero as a gas cap to leave it. Batch shapes match `ProposeListAdapter`.
contract ProposeStepAdapterCap is ScriptUtils {
    function run(address metaVifi, address adapter, uint256 newCap, uint256 readGas, uint256 writeGas) external {
        _requireCode(metaVifi, "core");
        MetaVifi meta = MetaVifi(metaVifi);
        VifiGovernance gov = VifiGovernance(address(meta.governance()));
        address curator = Deploy.resolveGovernance(_config(), block.chainid).curator;

        SafeBatch.Call[] memory calls = Deploy.stepAdapterCapCall(meta, adapter, newCap, readGas, writeGas);
        uint32 delay = Deploy.curatorDelay(gov, curator, calls);
        _simulateCuratorBatch(gov, curator, calls, delay);
        console.log("simulated as the Curator: stepAdapterCap succeeds");
        if (newCap == 0 && meta.admissionParams(adapter).exposureCap != 0) {
            console.log("WARNING: a step to zero closes the venue for good. It can reopen only after it is");
            console.log("emptied, delisted and listed again.");
        }

        string memory fileStem = string.concat("step-adapter-cap.", vm.toLowercase(vm.toString(adapter)));
        string memory path;
        if (delay == 0) {
            path = _writeSafeBatch(
                curator, string.concat(fileStem, ".curator"), "Step AYC venue cap", "Curator steps one venue cap", calls
            );
        } else {
            path = _writeSafeBatch(
                curator,
                string.concat(fileStem, ".schedule.curator"),
                "Schedule AYC venue cap step",
                "Curator schedules the venue cap step",
                Deploy.scheduleCalls(gov, calls)
            );
            string memory executePath = _writeSafeBatch(
                curator,
                string.concat(fileStem, ".execute.curator"),
                "Execute AYC venue cap step",
                "The same Curator Safe executes the cap step after the delay",
                Deploy.executeCalls(gov, calls)
            );
            console.log("execute batch:  %s", executePath);
        }
        console.log("safe:           %s", curator);
        console.log("chain:          %s", block.chainid);
        console.log("MetaVifi:       %s", metaVifi);
        console.log("venue:          %s", adapter);
        console.log("new cap:        %s", newCap == AYC_KEEP_EXPOSURE_CAP ? "kept" : vm.toString(newCap));
        console.log("read gas:       %s", readGas == AYC_KEEP_GAS_CAP ? "kept" : vm.toString(readGas));
        console.log("write gas:      %s", writeGas == AYC_KEEP_GAS_CAP ? "kept" : vm.toString(writeGas));
        console.log("delay seconds:  %s", delay);
        console.log("batch:          %s", path);
    }
}
