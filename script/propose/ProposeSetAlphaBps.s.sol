// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";

/// @notice Checks a live currency and writes the Curator Safe batch that sets its fee split.
/// @dev This script sends no transaction. The simulation runs `setAlphaBps` as the configured Curator Safe, so an
/// unknown or terminated currency, or a value above 10_000 bps, stops the run before any batch is written. Batch
/// shapes match `ProposeListAdapter`. The value is the vault's share of the fee in bps and the Guarantors' rent takes
/// the rest. Only fees booked after the call use the new split.
contract ProposeSetAlphaBps is ScriptUtils {
    function run(address metaVifi, string calldata currencyName, uint256 alphaBps) external {
        _requireCode(metaVifi, "core");
        MetaVifi meta = MetaVifi(metaVifi);
        VifiGovernance gov = VifiGovernance(address(meta.governance()));
        address curator = Deploy.resolveGovernance(_config(), block.chainid).curator;
        bytes32 id = keccak256(bytes(currencyName));

        SafeBatch.Call[] memory calls = Deploy.setAlphaBpsCall(meta, id, alphaBps);
        uint32 delay = Deploy.curatorDelay(gov, curator, calls);
        uint256 oldAlphaBps = meta.currency(id).alphaBps;
        _simulateCuratorBatch(gov, curator, calls, delay);
        console.log("simulated as the Curator: setAlphaBps succeeds");

        string memory fileStem = string.concat("set-alpha-bps.", vm.toLowercase(currencyName));
        string memory path;
        if (delay == 0) {
            path = _writeSafeBatch(
                curator, string.concat(fileStem, ".curator"), "Set fee split", "Curator sets a fee split", calls
            );
        } else {
            path = _writeSafeBatch(
                curator,
                string.concat(fileStem, ".schedule.curator"),
                "Schedule fee split change",
                "Curator schedules the fee split change",
                Deploy.scheduleCalls(gov, calls)
            );
            string memory executePath = _writeSafeBatch(
                curator,
                string.concat(fileStem, ".execute.curator"),
                "Execute fee split change",
                "The same Curator Safe executes the fee split change after the delay",
                Deploy.executeCalls(gov, calls)
            );
            console.log("execute batch:  %s", executePath);
        }
        console.log("safe:           %s", curator);
        console.log("chain:          %s", block.chainid);
        console.log("MetaVifi:       %s", metaVifi);
        console.log("currency:       %s", currencyName);
        console.log("old vault bps:  %s", oldAlphaBps);
        console.log("new vault bps:  %s", alphaBps);
        console.log("delay seconds:  %s", delay);
        console.log("batch:          %s", path);
    }
}
