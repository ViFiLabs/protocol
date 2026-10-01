// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {ITokenizedStrategy} from "@yearn/interfaces/ITokenizedStrategy.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice Moves the float strategy's Yearn management, keeper, and performance-fee recipient
/// off the deploy key, toward the configured Owner (vifi#252).
/// @dev `BaseStrategy`'s constructor seats the deploy key (the broadcaster at genesis,
/// `[owner].address` then) as management, keeper, and fee recipient, and `Deploy.sweepRoles`
/// does not reach these - they are Yearn roles, not `VifiGovernance` roles. `DeployVifi`'s own
/// header already names this a management call on the deployed strategy, an interaction
/// rather than a deploy input; this script is that interaction.
/// @dev SETKEEPER AND SETPERFORMANCEFEERECIPIENT COMPLETE HERE. SETPENDINGMANAGEMENT DOES NOT.
/// Yearn's management transfer is two-step: this call can only propose the Owner as the new
/// management, and the Owner must separately call `acceptManagement()` with their own key -
/// a signature this script cannot supply on their behalf. Until they do, the deploy key keeps
/// acting as management (Yearn's own two-step contract, not a gap in this script).
/// @dev MUST BE SIGNED BY THE STRATEGY'S CURRENT MANAGEMENT. That is the deploy key immediately
/// after genesis; if a prior run of this script already moved it, run it again signed by
/// whoever holds management now - the check below names the actual holder either way.
///
///   make transfer-float-strategy-roles STRATEGY=0x...
contract TransferFloatStrategyRoles is ScriptUtils {
    function run(address strategy) external {
        _requireCode(strategy, "strategy");
        address owner = Deploy.resolveGovernance(_config(), block.chainid).owner;
        ITokenizedStrategy s = ITokenizedStrategy(strategy);
        address currentManagement = s.management();
        require(msg.sender == currentManagement, "signer is not the strategy's current management");

        console.log("strategy:            %s", strategy);
        console.log("current management:  %s", currentManagement);
        console.log("target (the Owner):  %s", owner);

        vm.startBroadcast(msg.sender);
        s.setKeeper(owner);
        s.setPerformanceFeeRecipient(owner);
        s.setPendingManagement(owner);
        vm.stopBroadcast();

        console.log("keeper set:                    %s", owner);
        console.log("performance fee recipient set: %s", owner);
        console.log("pending management proposed:   %s", owner);
        console.log("the Owner must now call acceptManagement() themselves to finish.");
    }
}
