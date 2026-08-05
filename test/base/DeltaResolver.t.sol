// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CurrencyLibrary} from "v4-core/src/types/Currency.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {Actions} from "src/libraries/Actions.sol";
import {Errors} from "src/utils/Errors.sol";
import {RouterFixtures} from "test/utils/RouterFixtures.sol";
import {RouterHarness} from "test/utils/RouterHarness.sol";
import {LockHarness} from "test/utils/LockHarness.sol";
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
        params[2] = abi.encode(CCY_A, USER, type(uint128).max);

        // The bound sits above anything the real primitive can produce, so the
        // take refuses and reports what the expansion actually credited.
        uint256 credited = 359_999_982_000_001;
        vm.expectRevert(
            abi.encodeWithSelector(Errors.VFR__MinimumOutNotMet.selector, uint256(type(uint128).max), credited)
        );
        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);
    }

    function test_isVFiat_addressShapedRegisteredIdUsesMint() public {
        uint256 amount = 17;
        // Real expansion output for 17 native USDC against the seeded VFE:
        // the 18d mint at O_R plus the forward swap, floored (CM 5.1).
        uint256 expectedOut = 611_999_947_980_008;
        bytes32 addressShapedCcy = _key(address(0x1234));
        // Registration, not key shape, distinguishes vFiat from external tokens.
        core.seedCurrency(addressShapedCcy, address(0x5678));
        core.seedExpansionVfe(addressShapedCcy, SEED_SR, SEED_YF, SEED_OR, SEED_CU, 0, 0);
        _fundAndApproveUsdc(router, amount);

        uint256[] memory actions = _actions3(Actions.EXPAND, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(addressShapedCcy, amount);
        params[1] = abi.encode(_key(address(usdc)), amount);
        params[2] = abi.encode(addressShapedCcy, USER, amount);

        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);

        assertEq(core.balanceOf(USER, uint256(addressShapedCcy)), expectedOut, "minted, not settled");
    }

    function test_pay_feeOnTransferCreditsReceivedAndFailsUnsettledClose() public {
        FeeOnTransferToken feeToken = new FeeOnTransferToken(100);
        (, RouterHarness feeRouter) = _deployPairFor(address(feeToken));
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
        (, RouterHarness tokenRouter) = _deployPairFor(address(token));
        token.mint(USER, 10);
        vm.prank(USER);
        token.approve(address(tokenRouter), 10);

        vm.expectRevert(abi.encodeWithSignature("Error(string)", "RevertingTransferFromToken: transfer disabled"));
        vm.prank(USER);
        _executeExpansion(tokenRouter, address(token), 10, 0);
    }

    function test_takeAll_bubblesRevertingTakeTransfer() public {
        RevertingToken token = new RevertingToken();
        (LockHarness pairCore, RouterHarness tokenRouter) = _deployPairFor(address(token));
        // Large enough that the contraction's native credit is non-zero.
        uint256 amount = 10e12;
        pairCore.seedClaim(CCY_A, USER, amount);
        token.mint(address(pairCore), amount / 1e12);
        vm.prank(USER);
        pairCore.approve(address(tokenRouter), uint256(CCY_A), amount);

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

        assertEq(pairCore.balanceOf(USER, uint256(CCY_A)), amount, "the claim survived the revert");
        assertEq(token.balanceOf(USER), 0);
    }
}
