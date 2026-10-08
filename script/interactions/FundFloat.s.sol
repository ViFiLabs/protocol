// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice An LP approves the float strategy and deposits its asset for vault shares.
contract FundFloat is ScriptUtils {
    function run(address strategy, uint256 assets) external returns (uint256 shares) {
        (address asset, uint256 quotedShares) = Deploy.checkFloatFunding(IERC4626(strategy), msg.sender, assets);
        console.log("asset:     %s", asset);
        console.log("strategy:  %s", strategy);
        console.log("LP:        %s", msg.sender);
        console.log("assets:    %s", assets);
        console.log("shares:    %s", quotedShares);

        vm.startBroadcast(msg.sender);
        require(IERC20(asset).approve(strategy, assets), "float approval failed");
        shares = IERC4626(strategy).deposit(assets, msg.sender);
        vm.stopBroadcast();
    }
}
