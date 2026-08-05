// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {stdError} from "@forge-std/Test.sol";
import {QuoterRevert} from "v4-periphery/src/libraries/QuoterRevert.sol";
import {IViFiRouter} from "src/interfaces/IViFiRouter.sol";
import {Actions} from "src/libraries/Actions.sol";
import {Errors} from "src/utils/Errors.sol";
import {RouterFixtures} from "test/utils/RouterFixtures.sol";

/// @notice The router's own permanent surface: entry guards, dispatch errors,
/// and the quote machinery's revert protocol.
/// @dev Composition flows over placeholder primitives live in
/// `ViFiRouter.flows.t.sol`; gas gates in `ViFiRouter.gas.t.sol`.
contract ViFiRouterTest is RouterFixtures {
    function test_execute_revertsOnExpiredDeadline() public {
        vm.warp(100);
        vm.expectRevert(abi.encodeWithSelector(Errors.VFR__DeadlineExpired.selector, 99, 100));
        productionRouter.execute("", 99);
    }

    function test_execute_revertsOnUnknownAction() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.VFR__UnknownAction.selector, 99));
        _executeOne(productionRouter, 99, "");
    }

    function test_execute_contractionRevertsUntilPrimitiveLands() public {
        vm.expectRevert(Errors.VFR__NotImplemented.selector);
        _executeOne(productionRouter, Actions.CONTRACT, abi.encode(CCY_A, uint256(1)));
    }

    function test_execute_swapRevertsUntilPrimitiveLands() public {
        vm.expectRevert(Errors.VFR__NotImplemented.selector);
        _executeOne(productionRouter, Actions.SWAP, abi.encode(CCY_A, bytes32(uint256(1)), true, uint256(1)));
    }

    function test_execute_modifyLiquidityRevertsUntilPrimitiveLands() public {
        vm.expectRevert(Errors.VFR__NotImplemented.selector);
        _executeOne(productionRouter, Actions.MODIFY_LIQUIDITY, abi.encode(CCY_A, bytes32(uint256(1)), int256(1), USER));
    }

    function test_execute_claimRevertsUntilPrimitiveLands() public {
        vm.expectRevert(Errors.VFR__NotImplemented.selector);
        _executeOne(productionRouter, Actions.CLAIM, abi.encode(CCY_A, uint256(1)));
    }

    function test_execute_revertsOnTruncatedParams() public {
        vm.expectRevert();
        _executeOne(productionRouter, Actions.EXPAND, hex"01");
    }

    function test_execute_quoteShapedCalldataDecodesAsPlan() public {
        // Quote handling is selected by a transient flag `execute` never sets,
        // so calldata shaped like a quote payload is decoded as a plan (and
        // fails plan-side) instead of reaching the quote path.
        bytes memory quoteShaped = abi.encode(uint256(Actions.EXPAND), abi.encode(CCY_A, uint256(1)), bytes32(0));
        vm.expectRevert();
        productionRouter.execute(quoteShaped, block.timestamp);
    }

    function test_quoteExactInputSingle_wrapsPrimitiveFailure() public {
        // An unregistered currency has no VFE, so the primitive rejects it.
        IViFiRouter.QuoteExactSingleParams memory quoteParams = IViFiRouter.QuoteExactSingleParams({
            ccy: keccak256("UNREGISTERED.v1"), wrapper: bytes32(0), zeroForOne: true, exactAmount: 1e6
        });

        // A genuine simulation failure surfaces wrapped in QuoterRevert's
        // UnexpectedRevertBytes, carrying the underlying revert data.
        vm.expectRevert(
            abi.encodeWithSelector(
                QuoterRevert.UnexpectedRevertBytes.selector, abi.encodeWithSelector(Errors.VFC__NotVFiat.selector)
            )
        );
        productionRouter.quoteExactInputSingle(quoteParams);
    }

    function test_quoteExactInputSingle_panicsIfCoreReturns() public {
        IViFiRouter.QuoteExactSingleParams memory quoteParams =
            IViFiRouter.QuoteExactSingleParams({ccy: CCY_A, wrapper: bytes32(0), zeroForOne: true, exactAmount: 1});
        vm.mockCall(address(core), abi.encodeWithSelector(core.unlock.selector), abi.encode(bytes("")));

        vm.expectRevert(stdError.assertionError);
        productionRouter.quoteExactInputSingle(quoteParams);
    }

    function test_constructorConfiguration_getters() public view {
        assertEq(address(productionRouter.core()), address(core));
        assertEq(productionRouter.usdc(), address(usdc));
    }
}
