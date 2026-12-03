// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @notice Adversarial ERC-4626 venue. Yield waits outside the vault until a withdrawal harvests it, so the share
/// price rises inside the call that pays the core. The adapter's valuation read before the pull does not show it
/// @dev Fee-free, 18-decimal shares over 6-decimal USDC, so the vault's own rounding stays below one raw unit
contract WithdrawHarvestVault is ERC4626 {
    using SafeERC20 for IERC20;

    address public immutable yieldSource;
    uint256 public pendingYield;

    constructor(IERC20 _asset, address _yieldSource) ERC20("Harvest USDC", "hUSDC") ERC4626(_asset) {
        yieldSource = _yieldSource;
    }

    function _decimalsOffset() internal pure override returns (uint8) {
        return 12;
    }

    function queueYield(uint256 amount) external {
        pendingYield = amount;
    }

    function harvest() public {
        uint256 amount = pendingYield;
        if (amount == 0) return;
        pendingYield = 0;
        IERC20(asset()).safeTransferFrom(yieldSource, address(this), amount);
    }

    function withdraw(uint256 assets, address receiver, address owner) public override returns (uint256 shares) {
        harvest();
        return super.withdraw(assets, receiver, owner);
    }
}
