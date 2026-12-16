// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {WipeableVault} from "test/utils/WipeableVault.sol";

/// @notice A wipeable ERC-4626 venue whose preview can be switched to revert, as a failing price source would
contract BreakableWipeableVault is WipeableVault {
    bool public broken;

    constructor(IERC20 asset_) WipeableVault(asset_) {}

    function setBroken(bool value) external {
        broken = value;
    }

    function previewRedeem(uint256 shares) public view override returns (uint256) {
        require(!broken, "BreakableWipeableVault: preview broken");
        return super.previewRedeem(shares);
    }
}
