// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";

/// @notice Writes the Safe batches that queue and run one upgrade through the upgrade timelock, or that cancel one.
/// @dev This script sends no transaction. It recomputes the CREATE2 address of each logic contract from this
/// checkout, simulates the queue as the Owner Safe and the run as the Guardian Safe, then writes the batches. The
/// operation id is in each file name. A queued operation gets only the execute batch.
contract ProposeUpgrade is ScriptUtils {
    function run(address core, string calldata upgrade, uint256 startSalt) external returns (bytes32 id) {
        _requireCode(core, "core");
        Deploy.Upgrade[] memory upgrades = Deploy.parseUpgrades(core, upgrade);
        string memory config = _config();
        for (uint256 i = 0; i < upgrades.length; i++) {
            Deploy.checkUpgradeLogic(upgrades[i].kind, upgrades[i].logic, core, config, startSalt);
        }

        TimelockController timelock = _timelock(core);
        VifiGovernance.Appointment memory safes = Deploy.resolveGovernance(config, block.chainid);
        Deploy.UpgradeOperation memory op = Deploy.upgradeOperation(timelock, Deploy.upgradeCalls(upgrades));
        bool queued = timelock.isOperationPending(op.id);
        _simulate(timelock, safes, op, queued);
        for (uint256 i = 0; i < upgrades.length; i++) {
            require(Deploy.liveLogic(upgrades[i].kind, upgrades[i].target) == upgrades[i].logic, "logic not live");
        }
        require(MetaVifi(core).upgrader() == address(timelock), "upgrader changed");

        _report(upgrades);
        console.log("chain:          %s", block.chainid);
        console.log("timelock:       %s", address(timelock));
        console.log("operation id:   %s", vm.toString(op.id));
        _write(safes, op, queued);
        id = op.id;
    }

    /// @notice Writes one batch for the Owner Safe and one for the Guardian Safe. Either cancels the operation `id`.
    function cancel(address core, bytes32 id) external {
        _requireCode(core, "core");
        TimelockController timelock = _timelock(core);
        require(timelock.isOperationPending(id), "operation not pending");
        VifiGovernance.Appointment memory safes = Deploy.resolveGovernance(_config(), block.chainid);
        SafeBatch.Call[] memory calls = _one(
            SafeBatch.Call({to: address(timelock), value: 0, data: abi.encodeCall(TimelockController.cancel, (id))})
        );

        uint256 snapshot = vm.snapshotState();
        _runAs(safes.owner, calls);
        vm.revertToState(snapshot);
        _runAs(safes.guardian, calls);

        string memory stem = string.concat("upgrade.", vm.toString(id), ".cancel.");
        string memory description = string.concat("Cancels upgrade operation ", vm.toString(id));
        console.log(
            "owner batch:    %s",
            _writeSafeBatch(safes.owner, string.concat(stem, "owner"), "Cancel upgrade", description, calls)
        );
        console.log(
            "guardian batch: %s",
            _writeSafeBatch(safes.guardian, string.concat(stem, "guardian"), "Cancel upgrade", description, calls)
        );
        console.log("delete the queue and execute files of this operation");
    }

    function _timelock(address core) private view returns (TimelockController) {
        return TimelockController(payable(MetaVifi(core).upgrader()));
    }

    function _one(SafeBatch.Call memory c) private pure returns (SafeBatch.Call[] memory calls) {
        calls = new SafeBatch.Call[](1);
        calls[0] = c;
    }

    /// @dev Queues the operation as the Owner Safe unless it waits already, then runs it as the Guardian Safe at its
    /// ready time.
    function _simulate(
        TimelockController timelock,
        VifiGovernance.Appointment memory safes,
        Deploy.UpgradeOperation memory op,
        bool queued
    ) private {
        uint256 nowTimestamp = block.timestamp;
        if (!queued) _runAs(safes.owner, _one(op.schedule));
        uint256 ready = timelock.getTimestamp(op.id);
        if (ready > nowTimestamp) vm.warp(ready);
        _runAs(safes.guardian, _one(op.execute));
        vm.warp(nowTimestamp);
    }

    /// @dev What a signer compares with the release: each contract, its old and new logic and the call it runs.
    function _report(Deploy.Upgrade[] memory upgrades) private pure {
        for (uint256 i = 0; i < upgrades.length; i++) {
            console.log("%s at %s", upgrades[i].name, upgrades[i].target);
            console.log("  old logic:    %s", upgrades[i].previous);
            console.log("  new logic:    %s", upgrades[i].logic);
            console.log("  call:         %s", vm.toString(upgrades[i].data));
        }
    }

    function _write(VifiGovernance.Appointment memory safes, Deploy.UpgradeOperation memory op, bool queued) private {
        string memory id = vm.toString(op.id);
        string memory stem = string.concat("upgrade.", id);
        if (!queued) {
            console.log(
                "queue batch:    %s",
                _writeSafeBatch(
                    safes.owner,
                    string.concat(stem, ".schedule.owner"),
                    "Queue upgrade",
                    string.concat("The Owner Safe queues upgrade operation ", id),
                    _one(op.schedule)
                )
            );
        }
        console.log(
            "execute batch:  %s",
            _writeSafeBatch(
                safes.guardian,
                string.concat(stem, ".execute.guardian"),
                "Execute upgrade",
                string.concat("The Guardian Safe runs upgrade operation ", id, " after the delay"),
                _one(op.execute)
            )
        );
    }
}
