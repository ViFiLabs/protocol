// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CurrencyLibrary} from "v4-core/src/types/Currency.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {Actions} from "src/libraries/Actions.sol";
import {Errors} from "src/utils/Errors.sol";
import {RouterFixtures} from "test/utils/RouterFixtures.sol";
import {RouterHarness} from "test/utils/RouterHarness.sol";
import {FeeOnTransferToken, RevertingToken, RevertingTransferFromToken} from "test/utils/TokenMocks.sol";

/// @notice Settlement routing, bounds, the registration discriminator, and the
/// external-token trust boundaries.
/// @dev Deltas are produced through RouterHarness's placeholder primitive arms;
/// the behavior under test is the settlement layer those deltas feed.
contract DeltaResolverTest is RouterFixtures {
    function test_settleAll_noopWithoutDebt() public {
        uint256[] memory actions = new uint256[](1);
        actions[0] = Actions.SETTLE_ALL;
        bytes[] memory params = new bytes[](1);
        params[0] = abi.encode(_key(address(usdc)), uint256(0));

        vm.prank(USER);
        productionRouter.execute(abi.encode(actions, params), block.timestamp);

        assertEq(productionRouter.msgSender(), address(0));
    }

    function test_takeAll_noopWithoutCredit() public {
        uint256[] memory actions = new uint256[](1);
        actions[0] = Actions.TAKE_ALL;
        bytes[] memory params = new bytes[](1);
        params[0] = abi.encode(CCY_A, USER, uint256(0));

        vm.prank(USER);
        productionRouter.execute(abi.encode(actions, params), block.timestamp);

        assertEq(productionRouter.msgSender(), address(0));
    }

    function test_settleAll_revertsWhenMaximumInputExceeded() public {
        uint256 amount = 10;
        uint256[] memory actions = new uint256[](2);
        actions[0] = Actions.EXPAND;
        actions[1] = Actions.SETTLE_ALL;
        bytes[] memory params = new bytes[](2);
        params[0] = abi.encode(CCY_A, amount);
        params[1] = abi.encode(_key(address(usdc)), amount - 1);

        vm.expectRevert(abi.encodeWithSelector(Errors.VFR__MaximumInExceeded.selector, amount - 1, amount));
        router.execute(abi.encode(actions, params), block.timestamp);
    }

    function test_takeAll_revertsWhenMinimumOutputNotMet() public {
        uint256 amount = 10;
        _fundAndApproveUsdc(router, amount);
        uint256[] memory actions = _actions3(Actions.EXPAND, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, amount);
        params[1] = abi.encode(_key(address(usdc)), amount);
        params[2] = abi.encode(CCY_A, USER, amount + 1);

        vm.expectRevert(abi.encodeWithSelector(Errors.VFR__MinimumOutNotMet.selector, amount + 1, amount));
        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);
    }

    function test_isVFiat_addressShapedRegisteredIdUsesMint() public {
        uint256 amount = 17;
        bytes32 addressShapedCcy = _key(address(0x1234));
        // Registration, not key shape, distinguishes vFiat from external tokens.
        core.seedCurrency(addressShapedCcy, address(0x5678));
        _fundAndApproveUsdc(router, amount);

        uint256[] memory actions = _actions3(Actions.EXPAND, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(addressShapedCcy, amount);
        params[1] = abi.encode(_key(address(usdc)), amount);
        params[2] = abi.encode(addressShapedCcy, USER, amount);

        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);

        assertEq(core.balanceOf(USER, uint256(addressShapedCcy)), amount);
    }

    function test_pay_feeOnTransferCreditsReceivedAndFailsUnsettledClose() public {
        FeeOnTransferToken feeToken = new FeeOnTransferToken(100);
        RouterHarness feeRouter = new RouterHarness(core, address(feeToken));
        uint256 amount = 10_000;
        feeToken.mint(USER, amount);
        vm.prank(USER);
        feeToken.approve(address(feeRouter), amount);

        vm.expectRevert(Errors.VFC__CurrencyNotSettled.selector);
        vm.prank(USER);
        _executeExpansion(feeRouter, address(feeToken), amount, 0);
        assertEq(feeToken.balanceOf(USER), amount);
    }

    function test_pay_bubblesRevertingTransferFrom() public {
        RevertingTransferFromToken token = new RevertingTransferFromToken();
        RouterHarness tokenRouter = new RouterHarness(core, address(token));
        token.mint(USER, 10);
        vm.prank(USER);
        token.approve(address(tokenRouter), 10);

        vm.expectRevert(abi.encodeWithSignature("Error(string)", "RevertingTransferFromToken: transfer disabled"));
        vm.prank(USER);
        _executeExpansion(tokenRouter, address(token), 10, 0);
    }

    function test_takeAll_bubblesRevertingTakeTransfer() public {
        RevertingToken token = new RevertingToken();
        RouterHarness tokenRouter = new RouterHarness(core, address(token));
        uint256 amount = 10;
        core.seedClaim(CCY_A, USER, amount);
        token.mint(address(core), amount);
        vm.prank(USER);
        core.approve(address(tokenRouter), uint256(CCY_A), amount);

        bytes memory reason = abi.encodeWithSignature("Error(string)", "RevertingToken: transfer disabled");
        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(token),
                RevertingToken.transfer.selector,
                reason,
                abi.encodeWithSelector(CurrencyLibrary.ERC20TransferFailed.selector)
            )
        );
        vm.prank(USER);
        _executeContraction(tokenRouter, address(token), amount);

        assertEq(core.balanceOf(USER, uint256(CCY_A)), amount);
        assertEq(token.balanceOf(USER), 0);
    }
}
