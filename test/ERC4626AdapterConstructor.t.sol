// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {ApproveRefusingToken} from "test/utils/ApproveRefusingToken.sol";

/// @notice The `ERC4626Adapter` constructor's allowance, with no fork: the vault and token are arguments, so a
/// token that refuses the approval is reached directly.
contract ERC4626AdapterConstructorTest is Test {
    address internal metaVifi = makeAddr("metaVifi");

    function test_constructor_approvesTheVaultForTheMaximum() public {
        address usdc = address(new MockUSDC());
        address vault = address(new MockERC4626(IERC20(usdc), "Vault", "VLT"));

        ERC4626Adapter adapter = new ERC4626Adapter(metaVifi, usdc, vault);

        assertEq(IERC20(usdc).allowance(address(adapter), vault), type(uint256).max, "usdc approval to the vault");
    }

    function test_constructor_revertsWhenTheTokenRefusesTheApproval() public {
        address token = address(new ApproveRefusingToken());
        address vault = address(new MockERC4626(IERC20(token), "Vault", "VLT"));

        vm.expectRevert(abi.encodeWithSelector(SafeERC20.SafeERC20FailedOperation.selector, token));
        new ERC4626Adapter(metaVifi, token, vault);
    }
}
