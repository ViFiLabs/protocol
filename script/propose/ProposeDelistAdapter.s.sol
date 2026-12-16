// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";

/// @notice Checks a listed AYC venue and writes the Curator Safe batch that delists it.
/// @dev This script sends no transaction. The simulation runs `delistAdapter` as the configured
/// Curator Safe, so a venue that still holds value or a watermark, or whose valuation read fails, stops the run
/// before any batch is written. An open venue with a basis left stops it too. An empty venue (principal and
/// watermark zero) whose valuation read fails does not stop it: the batch retires that address for good, with
/// nothing swept, and the shares gifted to it stay in the adapter for `recoverRetiredVenue`. A closed venue that
/// answers zero with a basis left does not stop it either: the batch retires it for good, its shares and basis stay
/// in the adapter and the address can
/// never be listed again, and the run prints a warning for it. `recoverRetiredVenue` can redeem the shares later, and
/// pays only once the adapter's value reads above zero again. Batch shapes match `ProposeListAdapter`.
contract ProposeDelistAdapter is ScriptUtils {
    function run(address metaVifi, address adapter) external {
        _requireCode(metaVifi, "core");
        MetaVifi meta = MetaVifi(metaVifi);
        VifiGovernance gov = VifiGovernance(address(meta.governance()));
        address curator = Deploy.resolveGovernance(_config(), block.chainid).curator;

        SafeBatch.Call[] memory calls = Deploy.delistAdapterCall(meta, adapter);
        uint32 delay = Deploy.curatorDelay(gov, curator, calls);
        _simulateCuratorBatch(gov, curator, calls, delay);
        console.log("simulated as the Curator: delistAdapter succeeds");
        // The simulation passed, so a nonzero principal here means the delisting retires the adapter.
        uint256 principal = IBaseAYCAdapter(adapter).principal();
        if (principal != 0) {
            console.log(
                "WARNING: this delisting retires the adapter for good. Its principal %s stays in it,", principal
            );
            console.log("with its shares. The address can never be listed again. recoverRetiredVenue redeems");
            console.log("the shares only once the adapter's value reads above zero again.");
        } else {
            // A delisting that passed with a failing valuation read is the retirement of an empty venue.
            try IBaseAYCAdapter(adapter).valuationInUSDC() returns (uint256) {}
            catch {
                console.log("WARNING: the venue's valuation read fails, so this delisting retires the adapter for");
                console.log("good with nothing swept. Whatever shares it holds stay in it, and recoverRetiredVenue");
                console.log("redeems them once the valuation answers. The address can never be listed again.");
            }
        }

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
        console.log("MetaVifi:       %s", metaVifi);
        console.log("venue:          %s", adapter);
        console.log("delay seconds:  %s", delay);
        console.log("batch:          %s", path);
    }
}
