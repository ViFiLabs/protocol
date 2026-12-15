// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";

/// @notice Writes the Owner and Admin Safe batches that set the Curator's execution delay and the role grant delay on
/// the live role table, which genesis leaves at zero.
/// @dev This script sends no transaction. The Owner Safe sends `grantRole` for the Curator (a raise applies at
/// once, a cut after the difference). The Admin Safe sends `setGrantDelay` for each of the five roles, because
/// that door is the Admin's, and it applies five days later. A call whose role already reads the target is left
/// out, and a change still pending counts as done, so a rerun after the batch has run writes nothing. Each
/// batch is simulated as its Safe first, and the result is read back from the role. The values are arguments,
/// never config. It returns the two batches for the test that drives it.
contract ProposeSetRoleDelays is ScriptUtils {
    function run(address metaVifi, uint32 curatorDelay, uint32 grantDelay)
        external
        returns (SafeBatch.Call[] memory ownerCalls, SafeBatch.Call[] memory adminCalls)
    {
        _requireCode(metaVifi, "core");
        VifiGovernance gov = VifiGovernance(address(MetaVifi(metaVifi).governance()));
        VifiGovernance.Appointment memory holders = Deploy.resolveGovernance(_config(), block.chainid);

        ownerCalls = Deploy.curatorDelayCalls(gov, holders.curator, curatorDelay);
        // A role grant delay change stays pending for the minimum setback or the size of a cut, and the live read
        // shows only the value in force. Reading after the longest such wait counts every pending change, so a
        // rerun never proposes one twice. The clock is read through the cheatcode: the compiler may re-read
        // `block.timestamp` after a warp.
        uint256 nowTimestamp = vm.getBlockTimestamp();
        uint256 wait = Deploy.grantDelayWait(gov);
        vm.warp(nowTimestamp + wait);
        adminCalls = Deploy.grantDelayCalls(gov, grantDelay);
        vm.warp(nowTimestamp);
        require(ownerCalls.length + adminCalls.length != 0, "role delays: already at the targets");

        string memory ownerPath;
        string memory adminPath;
        if (ownerCalls.length != 0) {
            _runAs(holders.owner, ownerCalls);
            (, uint32 current, uint32 pending,) = gov.getAccess(gov.CURATOR_ROLE(), holders.curator);
            require(current == curatorDelay || pending == curatorDelay, "role delays: curator delay not applied");
            console.log("simulated as the Owner: the Curator's delay call succeeds");
            ownerPath = _writeSafeBatch(
                holders.owner,
                "set-role-delays.owner",
                "Set the Curator execution delay",
                "Owner sets the Curator's execution delay",
                ownerCalls
            );
        }
        if (adminCalls.length != 0) {
            _runAs(holders.admin, adminCalls);
            vm.warp(nowTimestamp + wait);
            require(
                gov.getRoleGrantDelay(gov.CURATOR_ROLE()) == grantDelay, "role delays: role grant delay not applied"
            );
            vm.warp(nowTimestamp);
            console.log("simulated as the Admin: the role grant delay calls succeed");
            adminPath = _writeSafeBatch(
                holders.admin,
                "set-role-delays.admin",
                "Set the role grant delay",
                "Admin sets the role grant delay",
                adminCalls
            );
        }

        console.log("chain:            %s", block.chainid);
        console.log("VifiGovernance:   %s", address(gov));
        console.log("curator delay:    %s", curatorDelay);
        console.log("role grant delay: %s", grantDelay);
        console.log("owner safe:       %s", holders.owner);
        console.log("owner batch:      %s", ownerPath);
        console.log("admin safe:       %s", holders.admin);
        console.log("admin batch:      %s", adminPath);
        console.log("A role grant delay change applies at most %s seconds after the Admin batch runs.", wait);
    }
}
