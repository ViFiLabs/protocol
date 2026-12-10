// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";

/// @notice Checks a deployed AYC venue and writes the Curator Safe batch that lists it.
/// @dev The venue already exists (`deploy-ayc-adapter` or `deploy-susds-adapter`). This script sends no transaction and
/// can run again against the same adapter when governance state changes. The proposal
/// simulates every call as the configured Curator Safe before writing the batch. An immediate
/// Curator receives one direct batch. A delayed Curator receives schedule and execute batches
/// for the same Safe, exactly like `ProposeCurrencyAdmission`.
contract ProposeListAdapter is ScriptUtils {
    function run(address metaVifi, address adapter) external {
        _requireCode(metaVifi, "core");
        _requireCode(adapter, "adapter");
        require(IBaseAYCAdapter(adapter).metaVifi() == metaVifi, "adapter core");
        MetaVifi meta = MetaVifi(metaVifi);
        VifiGovernance gov = VifiGovernance(address(meta.governance()));
        address curator = Deploy.resolveGovernance(_config(), block.chainid).curator;
        // The venue's config rows, with the exposure cap held to the core's ramp bound after the first listing.
        DataTypes.AdmissionParams memory params = Deploy.listingParams(meta, _config(), block.chainid, adapter);
        uint256 configuredCap =
            Deploy.resolveAdmissionParams(
            _config(), block.chainid, Deploy.listedVenue(_config(), block.chainid, adapter)
        )
        .exposureCap;
        if (params.exposureCap != configuredCap) {
            console.log("WARNING: exposureCap is held to the ramp bound, below the configured %s", configuredCap);
        }

        SafeBatch.Call[] memory calls = Deploy.listAdapterCall(meta, BaseAYCAdapter(adapter), params);
        uint32 delay = Deploy.curatorDelay(gov, curator, calls);
        _simulateCuratorBatch(gov, curator, calls, delay);
        console.log("simulated as the Curator: listAdapter succeeds");

        string memory fileStem = string.concat("list-adapter.", vm.toLowercase(vm.toString(adapter)));
        string memory path;
        if (delay == 0) {
            path = _writeSafeBatch(
                curator, string.concat(fileStem, ".curator"), "List AYC venue", "Curator lists one AYC venue", calls
            );
        } else {
            path = _writeSafeBatch(
                curator,
                string.concat(fileStem, ".schedule.curator"),
                "Schedule AYC venue listing",
                "Curator schedules the venue listing",
                Deploy.scheduleCalls(gov, calls)
            );
            string memory executePath = _writeSafeBatch(
                curator,
                string.concat(fileStem, ".execute.curator"),
                "Execute AYC venue listing",
                "The same Curator Safe executes the listing after the delay",
                Deploy.executeCalls(gov, calls)
            );
            console.log("execute batch:  %s", executePath);
        }
        console.log("safe:           %s", curator);
        console.log("chain:          %s", block.chainid);
        console.log("MetaVifi:       %s", metaVifi);
        console.log("venue:          %s", adapter);
        console.log("exposureCap:    %s", params.exposureCap);
        console.log("maxGainBps:     %s", params.maxGainBps);
        console.log("maxGainRateBps: %s", params.maxGainRateBps);
        console.log("maxAge:         %s", params.maxAge);
        console.log("freezeWindow:   %s", params.freezeWindow);
        console.log("readGas:        %s", params.readGas);
        console.log("writeGas:       %s", params.writeGas);
        console.log("delay seconds:  %s", delay);
        console.log("batch:          %s", path);
    }
}
