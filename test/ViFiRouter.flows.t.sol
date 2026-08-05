// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IViFiRouter} from "src/interfaces/IViFiRouter.sol";
import {Actions} from "src/libraries/Actions.sol";
import {ActionConstants} from "src/libraries/ActionConstants.sol";
import {Errors} from "src/utils/Errors.sol";
import {RouterFixtures} from "test/utils/RouterFixtures.sol";
import {RouterHarness} from "test/utils/RouterHarness.sol";
import {MockToken, ReentrantRouterToken} from "test/utils/TokenMocks.sol";

/// @notice Composition flows across the router's primitive arms.
/// @dev Quarantine lifted. All three primitive arms are real (#94, #35, #41),
/// so every amount here is a golden value computed from the CM 5.1, 5.2 and 5.7
/// rows, and every leg crosses the decimal boundary as production does. Nothing
/// in this file encodes a placeholder any more; the settlement, lock-close and
/// reentrancy properties it also carries were always permanent.
contract ViFiRouterFlowsTest is RouterFixtures {
    function test_execute_expansionSettlesExternalAndTakesVFiat() public {
        uint256 amount = 1_000_000;
        _fundAndApproveUsdc(router, amount);

        uint256[] memory actions = _actions3(Actions.EXPAND, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, amount);
        params[1] = abi.encode(_key(address(usdc)), amount);
        params[2] = abi.encode(CCY_A, USER, amount);

        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);

        // Golden: 1 USDC against the seeded VFE mints at O_R and swaps the
        // minted R forward, both legs floored (CM 5.1).
        uint256 expectedOut = 35_821_782_178_217_821_782;
        assertEq(usdc.balanceOf(USER), 0);
        assertEq(usdc.balanceOf(address(core)), amount);
        assertEq(core.balanceOf(USER, uint256(CCY_A)), expectedOut);
        assertEq(router.msgSender(), address(0));
    }

    function test_execute_contractionSettlesVFiatAndTakesExternal() public {
        uint256 amount = 2e18;
        // Golden: the exit row against the seeded VFE, floored to native 6d.
        uint256 nativeOut = 55_509;
        core.seedHolder(CCY_A, USER, amount);
        usdc.mint(address(core), 1_000e6);
        vm.prank(USER);
        core.approve(address(router), uint256(CCY_A), amount);

        uint256[] memory actions = _actions3(Actions.CONTRACT, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, amount);
        params[1] = abi.encode(CCY_A, amount);
        params[2] = abi.encode(_key(address(usdc)), USER, nativeOut);

        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);

        assertEq(core.balanceOf(USER, uint256(CCY_A)), 0);
        assertEq(usdc.balanceOf(USER), nativeOut);
    }

    function test_execute_crossCurrencyUsesOpenDeltaWithoutSettlingUsdc() public {
        uint256 amount = 5e18;
        core.seedHolder(CCY_A, USER, amount);
        vm.prank(USER);
        core.approve(address(router), uint256(CCY_A), amount);

        // The contraction's USDC credit becomes the following expansion's input.
        uint256[] memory actions = new uint256[](4);
        actions[0] = Actions.CONTRACT;
        actions[1] = Actions.EXPAND;
        actions[2] = Actions.SETTLE_ALL;
        actions[3] = Actions.TAKE_ALL;
        bytes[] memory params = new bytes[](4);
        params[0] = abi.encode(CCY_A, amount);
        params[1] = abi.encode(CCY_B, ActionConstants.OPEN_DELTA);
        params[2] = abi.encode(CCY_A, amount);
        params[3] = abi.encode(CCY_B, USER, uint256(0));

        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);

        // The exit's native USDC credit becomes the entry's input, so the
        // second leg mints the golden output against that native figure.
        uint256 nativeCredit = 138_600;
        assertEq(router.lastAmountIn(), nativeCredit, "the open delta fed the entry natively");
        assertEq(core.balanceOf(USER, uint256(CCY_A)), 0);
        assertEq(core.balanceOf(USER, uint256(CCY_B)), 4_986_146_993_067_608_294);
        assertEq(usdc.balanceOf(address(core)), 0);
    }

    function test_execute_repeatedSettlementCodeClearsTwoVFiatKeys() public {
        uint256 amountA = 3e18;
        uint256 amountB = 4e18;
        core.seedHolder(CCY_A, USER, amountA);
        core.seedHolder(CCY_B, USER, amountB);
        uint256 nativeOut = 194_155; // golden: both exits, floored
        usdc.mint(address(core), 1_000e6);
        vm.startPrank(USER);
        core.approve(address(router), uint256(CCY_A), amountA);
        core.approve(address(router), uint256(CCY_B), amountB);
        vm.stopPrank();

        uint256[] memory actions = new uint256[](5);
        actions[0] = Actions.CONTRACT;
        actions[1] = Actions.CONTRACT;
        actions[2] = Actions.SETTLE_ALL;
        actions[3] = Actions.SETTLE_ALL;
        actions[4] = Actions.TAKE_ALL;
        bytes[] memory params = new bytes[](5);
        params[0] = abi.encode(CCY_A, amountA);
        params[1] = abi.encode(CCY_B, amountB);
        params[2] = abi.encode(CCY_A, amountA);
        params[3] = abi.encode(CCY_B, amountB);
        params[4] = abi.encode(_key(address(usdc)), USER, nativeOut);

        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);

        assertEq(core.balanceOf(USER, uint256(CCY_A)), 0);
        assertEq(core.balanceOf(USER, uint256(CCY_B)), 0);
        assertEq(usdc.balanceOf(USER), nativeOut);
    }

    function test_execute_swapRwaToSyntheticSettlesWrapperAndMintsVFiat() public {
        uint256 amount = 8e18;
        MockToken rwaFiat = new MockToken("RWA Fiat", "RWA", 18);
        bytes32 wrapper = _key(address(rwaFiat));
        _seedSwapBook(wrapper);
        // Golden: the curve's output for 8 vFiat into a balanced book at A=1000.
        uint256 expectedOut = 7_999_999_936_063_936_570;
        rwaFiat.mint(USER, amount);
        vm.prank(USER);
        rwaFiat.approve(address(router), amount);

        uint256[] memory actions = _actions3(Actions.SWAP, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, wrapper, false, amount);
        params[1] = abi.encode(wrapper, amount);
        params[2] = abi.encode(CCY_A, USER, expectedOut);

        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);

        assertEq(rwaFiat.balanceOf(address(core)), amount);
        assertEq(core.balanceOf(USER, uint256(CCY_A)), SEED_HOLDINGS + expectedOut);
    }

    function test_execute_swapSyntheticToRwaBurnsVFiatAndTakesWrapper() public {
        uint256 amount = 9e18;
        MockToken rwaFiat = new MockToken("RWA Fiat", "RWA", 18);
        bytes32 wrapper = _key(address(rwaFiat));
        _seedSwapBook(wrapper);
        uint256 expectedOut = 8_999_999_919_080_919_801;
        rwaFiat.mint(address(core), amount);
        vm.prank(USER);
        core.approve(address(router), uint256(CCY_A), amount);

        uint256[] memory actions = _actions3(Actions.SWAP, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, wrapper, true, amount);
        params[1] = abi.encode(CCY_A, amount);
        params[2] = abi.encode(wrapper, USER, expectedOut);

        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);

        assertEq(core.balanceOf(USER, uint256(CCY_A)), SEED_HOLDINGS - amount, "the exact input left the wallet");
        assertEq(rwaFiat.balanceOf(USER), expectedOut);
    }

    function test_execute_partialSettlementRevertsAtCoreClose() public {
        uint256 amount = 10;
        _fundAndApproveUsdc(router, amount);
        uint256[] memory actions = new uint256[](2);
        actions[0] = Actions.EXPAND;
        actions[1] = Actions.SETTLE_ALL;
        bytes[] memory params = new bytes[](2);
        params[0] = abi.encode(CCY_A, amount);
        params[1] = abi.encode(_key(address(usdc)), amount);

        vm.expectRevert(Errors.VFC__CurrencyNotSettled.selector);
        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);
        assertEq(usdc.balanceOf(USER), amount);
    }

    function test_execute_reentrantTokenCannotOpenNestedPlan() public {
        ReentrantRouterToken token = new ReentrantRouterToken();
        (, RouterHarness tokenRouter) = _deployPairFor(address(token));
        token.setRouter(IViFiRouter(address(tokenRouter)));
        token.mint(USER, 10);
        vm.prank(USER);
        token.approve(address(tokenRouter), 10);

        vm.expectRevert(Errors.VFC__AlreadyUnlocked.selector);
        vm.prank(USER);
        _executeExpansion(tokenRouter, address(token), 10, 0);
        assertEq(token.balanceOf(USER), 10);
    }

    function test_fuzz_quoteMatchesExecuteAndNeverMutates(uint128 rawAmount) public {
        uint256 amount = bound(uint256(rawAmount), 1, 1e24);
        IViFiRouter.QuoteExactSingleParams memory quoteParams = IViFiRouter.QuoteExactSingleParams({
            ccy: CCY_A, wrapper: bytes32(0), zeroForOne: true, exactAmount: amount
        });

        // The quote executes the primitive path, then its result revert rolls back every write.
        uint256 wFBefore = core.wFOf(CCY_A);
        uint256 tokenBefore = usdc.balanceOf(address(core));
        uint256 claimBefore = core.balanceOf(USER, uint256(CCY_A));
        vm.prank(USER);
        (uint256 quoted, uint256 gasEstimate) = router.quoteExactInputSingle(quoteParams);

        assertGt(gasEstimate, 0);
        assertEq(core.wFOf(CCY_A), wFBefore);
        assertEq(usdc.balanceOf(address(core)), tokenBefore);
        assertEq(core.balanceOf(USER, uint256(CCY_A)), claimBefore);
        assertEq(router.lastAmountIn(), 0);
        assertEq(router.msgSender(), address(0));

        _fundAndApproveUsdc(router, amount);
        uint256[] memory actions = _actions3(Actions.EXPAND, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, amount);
        params[1] = abi.encode(_key(address(usdc)), amount);
        params[2] = abi.encode(CCY_A, USER, quoted);
        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);

        assertEq(core.balanceOf(USER, uint256(CCY_A)), quoted);
    }

    /// @dev Each shape carries its own input domain: the boundary legs are
    /// native USDC, the vFiat and wrapper legs 18d. Every arm is real, so every
    /// shape quotes protocol maths.
    function test_quoteExactInputSingle_routesEverySingleHopShape() public {
        bytes32 wrapper = _key(address(0x1234));

        // EXPAND: 123 USDC in, the golden mint-plus-swap out.
        IViFiRouter.QuoteExactSingleParams memory quoteParams =
            IViFiRouter.QuoteExactSingleParams({ccy: CCY_A, wrapper: bytes32(0), zeroForOne: true, exactAmount: 123e6});
        (uint256 amountOut,) = router.quoteExactInputSingle(quoteParams);
        assertEq(amountOut, 3_206_825_112_107_623_318_385, "expansion quotes the real row");

        // CONTRACT: 123 vFiat committed, the real exit row's native credit out.
        quoteParams.zeroForOne = false;
        quoteParams.exactAmount = 123e18;
        (amountOut,) = router.quoteExactInputSingle(quoteParams);
        assertEq(amountOut, 3_358_315, "the exit quotes the real row, natively");

        // The wrapper shapes quote the real curve now (#41): a balanced book
        // prices a hair under par, and the same either way at the peg. The book
        // is seeded here, not in setUp, because listing one moves the fiat the
        // currency legs above are priced against.
        _seedSwapBook(wrapper);
        uint256 curveOut = 122_999_984_886_115_515_063;
        quoteParams.wrapper = wrapper;
        quoteParams.zeroForOne = true;
        (amountOut,) = router.quoteExactInputSingle(quoteParams);
        assertEq(amountOut, curveOut, "the wrapper leg quotes the real curve");

        quoteParams.zeroForOne = false;
        (amountOut,) = router.quoteExactInputSingle(quoteParams);
        assertEq(amountOut, curveOut, "and the same in reverse at the peg");
    }
}
