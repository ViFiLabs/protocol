// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {IViFiRouter} from "src/interfaces/IViFiRouter.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {Errors} from "src/utils/Errors.sol";
import {RouterFixtures} from "test/utils/RouterFixtures.sol";

/// @notice Constructor bindings and the transient caller lifecycle.
contract ViFiRouterStorageTest is RouterFixtures {
    function test_constructor_revertsOnZeroCore() public {
        vm.expectRevert(Errors.VFR__ZeroCore.selector);
        new ViFiRouter(IViFiCore(address(0)), address(usdc));
    }

    function test_constructor_revertsOnZeroUsdc() public {
        vm.expectRevert(Errors.VFR__ZeroUsdc.selector);
        new ViFiRouter(IViFiCore(address(core)), address(0));
    }

    function test_constructor_revertsOnUsdcMismatch() public {
        address routerUsdc = address(0xBEEF);

        vm.expectRevert(abi.encodeWithSelector(Errors.VFR__UsdcMismatch.selector, address(usdc), routerUsdc));
        new ViFiRouter(IViFiCore(address(core)), routerUsdc);
    }

    function test_msgSender_zeroOutsideActiveEntry() public view {
        assertEq(productionRouter.msgSender(), address(0));
    }

    function test_msgSender_clearedAfterExecute() public {
        // An empty plan opens and closes one session with no deltas.
        vm.prank(USER);
        productionRouter.execute(abi.encode(new uint256[](0), new bytes[](0)), block.timestamp);

        assertEq(productionRouter.msgSender(), address(0));
    }

    function test_msgSender_clearedAfterQuote() public {
        IViFiRouter.QuoteExactSingleParams memory quoteParams =
            IViFiRouter.QuoteExactSingleParams({ccy: CCY_A, wrapper: bytes32(0), zeroForOne: true, exactAmount: 1});

        vm.prank(USER);
        router.quoteExactInputSingle(quoteParams);

        assertEq(router.msgSender(), address(0));
    }
}
