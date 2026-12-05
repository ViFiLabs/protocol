// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";

/// @notice ERC-4626 venue whose whole position can be wiped out: the assets leave, the shares stay with the holder
/// and the vault keeps answering, with a value of zero
contract WipeableVault is ERC4626 {
    constructor(IERC20 asset_) ERC20("Wipeable venue", "WIPE") ERC4626(asset_) {}

    function realizeTotalLoss() external {
        IERC20(asset()).transfer(address(0xdead), totalAssets());
    }
}
