// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";

/// @notice Checks a live currency and writes the Curator Safe batch that moves its theta floor.
/// @dev This script sends no transaction. The simulation runs `setThetaMin` as the configured Curator Safe,
/// so an unknown or terminated currency, or a floor outside the core's band, stops the run before any batch
/// is written. Batch shapes match `ProposeListAdapter`. The floor is a WAD fraction of the currency's genesis
/// invariant. Raising it above the currency's theta now starts a breach as the call lands and shuts the vault's
/// share gate for as long as it stands, so the run prints a warning for it.
contract ProposeSetThetaMin is ScriptUtils {
    function run(address metaVifi, string calldata currencyName, uint256 thetaMin) external {
        _requireCode(metaVifi, "core");
        MetaVifi meta = MetaVifi(metaVifi);
        VifiGovernance gov = VifiGovernance(address(meta.governance()));
        address curator = Deploy.resolveGovernance(_config(), block.chainid).curator;
        bytes32 id = keccak256(bytes(currencyName));

        SafeBatch.Call[] memory calls = Deploy.setThetaMinCall(meta, id, thetaMin);
        uint32 delay = Deploy.curatorDelay(gov, curator, calls);
        uint256 oldFloor = meta.thetaMinOf(id);
        uint256 thetaNow = meta.theta(id);
        _simulateCuratorBatch(gov, curator, calls, delay);
        console.log("simulated as the Curator: setThetaMin succeeds");
        if (thetaMin > thetaNow) {
            console.log("WARNING: the new floor %s is above the currency's theta now, %s.", thetaMin, thetaNow);
            console.log("A breach starts when the call lands and the vault's share gate shuts while it stands.");
        }

        string memory fileStem = string.concat("set-theta-min.", vm.toLowercase(currencyName));
        string memory path;
        if (delay == 0) {
            path = _writeSafeBatch(
                curator, string.concat(fileStem, ".curator"), "Set theta floor", "Curator sets a theta floor", calls
            );
        } else {
            path = _writeSafeBatch(
                curator,
                string.concat(fileStem, ".schedule.curator"),
                "Schedule theta floor change",
                "Curator schedules the theta floor change",
                Deploy.scheduleCalls(gov, calls)
            );
            string memory executePath = _writeSafeBatch(
                curator,
                string.concat(fileStem, ".execute.curator"),
                "Execute theta floor change",
                "The same Curator Safe executes the theta floor change after the delay",
                Deploy.executeCalls(gov, calls)
            );
            console.log("execute batch:  %s", executePath);
        }
        console.log("safe:           %s", curator);
        console.log("chain:          %s", block.chainid);
        console.log("MetaVifi:       %s", metaVifi);
        console.log("currency:       %s", currencyName);
        console.log("old floor:      %s", oldFloor);
        console.log("new floor:      %s", thetaMin);
        console.log("theta now:      %s", thetaNow);
        console.log("delay seconds:  %s", delay);
        console.log("batch:          %s", path);
    }
}
