// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice Deploys new logic for the contracts an upgrade moves, through the CREATE2 proxy. It upgrades nothing.
/// @dev The constructor arguments come from the live core and `config.toml`. The printed `UPGRADE` goes to
/// `make check-upgrade` and `make propose-upgrade`. A rerun finds the same logic again, except for a hook, which
/// takes the next salt. One `startSalt` for the whole run lets the proposal recompute each address.
contract DeployUpgrade is ScriptUtils {
    function run(address core, string calldata targets, uint256 startSalt) external returns (string memory upgrade) {
        _requireCode(core, "core");
        string memory config = _config();
        string[] memory names = vm.split(targets, ",");

        vm.startBroadcast(msg.sender);
        for (uint256 i = 0; i < names.length; i++) {
            address logic = Deploy.deployUpgradeLogic(Deploy.upgradeKind(names[i]), core, config, startSalt);
            upgrade = string.concat(upgrade, i == 0 ? "" : ",", names[i], ":", vm.toString(logic));
        }
        vm.stopBroadcast();

        console.log("chain:     %s", block.chainid);
        console.log("core:      %s", core);
        console.log("UPGRADE=%s", upgrade);
        console.log("START_SALT=%s", startSalt);
    }
}
