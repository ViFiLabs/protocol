// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {BalanceDelta, BalanceDeltaLibrary} from "v4-core/src/types/BalanceDelta.sol";
import {CurrencyLibrary} from "v4-core/src/types/Currency.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {QuoterRevert} from "v4-periphery/src/libraries/QuoterRevert.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {IViFiRouter} from "src/interfaces/IViFiRouter.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {Actions} from "src/libraries/Actions.sol";
import {ActionConstants} from "src/libraries/ActionConstants.sol";
import {Errors} from "src/utils/Errors.sol";
import {LockHarness} from "test/utils/LockHarness.sol";
import {RouterHarness} from "test/utils/RouterHarness.sol";
import {
    MockToken,
    FeeOnTransferToken,
    RevertingToken,
    RevertingTransferFromToken,
    ReentrantRouterToken
} from "test/utils/TokenMocks.sol";

/// @notice Records decoded action arguments without invoking unfinished primitives.
/// @dev Used to freeze the action-code-to-parameter-tuple wire format.
contract DecodeRouterHarness is ViFiRouter {
    bytes32 public lastCcy;
    bytes32 public lastWrapper;
    bytes32 public lastKey;
    bool public lastDirection;
    uint256 public lastAmount;
    int256 public lastSharesDelta;
    address public lastAddress;

    constructor(IViFiCore core, address usdc) ViFiRouter(core, usdc) {}

    function _expand(bytes32 ccy, uint256 amount) internal override returns (BalanceDelta) {
        lastCcy = ccy;
        lastAmount = amount;
        return BalanceDeltaLibrary.ZERO_DELTA;
    }

    function _contract(bytes32 ccy, uint256 amount) internal override returns (BalanceDelta) {
        lastCcy = ccy;
        lastAmount = amount;
        return BalanceDeltaLibrary.ZERO_DELTA;
    }

    function _swap(bytes32 ccy, bytes32 wrapper, bool direction, uint256 amount)
        internal
        override
        returns (BalanceDelta)
    {
        lastCcy = ccy;
        lastWrapper = wrapper;
        lastDirection = direction;
        lastAmount = amount;
        return BalanceDeltaLibrary.ZERO_DELTA;
    }

    function _modifyLiquidity(bytes32 ccy, bytes32 wrapper, int256 sharesDelta, address who)
        internal
        override
        returns (BalanceDelta)
    {
        lastCcy = ccy;
        lastWrapper = wrapper;
        lastSharesDelta = sharesDelta;
        lastAddress = who;
        return BalanceDeltaLibrary.ZERO_DELTA;
    }

    function _claim(bytes32 ccy, uint256 amount) internal override returns (BalanceDelta) {
        lastCcy = ccy;
        lastAmount = amount;
        return BalanceDeltaLibrary.ZERO_DELTA;
    }

    function _settleAll(bytes32 key, uint256 maxAmount, address payer) internal override {
        lastKey = key;
        lastAmount = maxAmount;
        lastAddress = payer;
    }

    function _takeAll(bytes32 key, address recipient, uint256 minAmount) internal override {
        lastKey = key;
        lastAmount = minAmount;
        lastAddress = recipient;
    }
}

/// @notice Covers router plans, settlement, quoting, wire formats, and trust boundaries.
contract ViFiRouterTest is Test {
    bytes32 internal constant CCY_A = keccak256("NGN.v1");
    bytes32 internal constant CCY_B = keccak256("KES.v1");
    address internal constant PROXY_A = address(0xA11CE);
    address internal constant PROXY_B = address(0xB0B);
    address internal constant USER = address(0xCA11);

    LockHarness internal core;
    MockToken internal usdc;
    ViFiRouter internal productionRouter;
    RouterHarness internal router;
    DecodeRouterHarness internal decoder;

    /// @dev Deploys production, primitive-complete, and decode-recording router variants.
    function setUp() public {
        core = new LockHarness();
        usdc = new MockToken("USD Coin", "USDC", 6);
        productionRouter = new ViFiRouter(IViFiCore(address(core)), address(usdc));
        router = new RouterHarness(core, address(usdc));
        decoder = new DecodeRouterHarness(IViFiCore(address(core)), address(usdc));

        core.seedCurrency(CCY_A, PROXY_A);
        core.seedCurrency(CCY_B, PROXY_B);
        vm.label(USER, "user");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Integration plans                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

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

        assertEq(usdc.balanceOf(USER), 0);
        assertEq(usdc.balanceOf(address(core)), amount);
        assertEq(core.balanceOf(USER, uint256(CCY_A)), amount);
        assertEq(router.msgSender(), address(0));
    }

    function test_execute_contractionSettlesVFiatAndTakesExternal() public {
        uint256 amount = 2e18;
        core.seedClaim(CCY_A, USER, amount);
        usdc.mint(address(core), amount);
        vm.prank(USER);
        core.approve(address(router), uint256(CCY_A), amount);

        uint256[] memory actions = _actions3(Actions.CONTRACT, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, amount);
        params[1] = abi.encode(CCY_A, amount);
        params[2] = abi.encode(_key(address(usdc)), USER, amount);

        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);

        assertEq(core.balanceOf(USER, uint256(CCY_A)), 0);
        assertEq(usdc.balanceOf(USER), amount);
    }

    function test_execute_crossCurrencyUsesOpenDeltaWithoutSettlingUsdc() public {
        uint256 amount = 5e18;
        core.seedClaim(CCY_A, USER, amount);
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
        params[3] = abi.encode(CCY_B, USER, amount);

        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);

        assertEq(router.lastAmountIn(), amount);
        assertEq(core.balanceOf(USER, uint256(CCY_A)), 0);
        assertEq(core.balanceOf(USER, uint256(CCY_B)), amount);
        assertEq(usdc.balanceOf(address(core)), 0);
    }

    function test_execute_repeatedSettlementCodeClearsTwoVFiatKeys() public {
        uint256 amountA = 3e18;
        uint256 amountB = 4e18;
        core.seedClaim(CCY_A, USER, amountA);
        core.seedClaim(CCY_B, USER, amountB);
        usdc.mint(address(core), amountA + amountB);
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
        params[4] = abi.encode(_key(address(usdc)), USER, amountA + amountB);

        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);

        assertEq(core.balanceOf(USER, uint256(CCY_A)), 0);
        assertEq(core.balanceOf(USER, uint256(CCY_B)), 0);
        assertEq(usdc.balanceOf(USER), amountA + amountB);
    }

    function test_execute_addressShapedRegisteredIdUsesMint() public {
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

    function test_execute_singleSettleAllIsNoopWithoutDebt() public {
        uint256[] memory actions = new uint256[](1);
        actions[0] = Actions.SETTLE_ALL;
        bytes[] memory params = new bytes[](1);
        params[0] = abi.encode(_key(address(usdc)), uint256(0));

        vm.prank(USER);
        productionRouter.execute(abi.encode(actions, params), block.timestamp);

        assertEq(productionRouter.msgSender(), address(0));
    }

    function test_execute_singleTakeAllIsNoopWithoutCredit() public {
        uint256[] memory actions = new uint256[](1);
        actions[0] = Actions.TAKE_ALL;
        bytes[] memory params = new bytes[](1);
        params[0] = abi.encode(CCY_A, USER, uint256(0));

        vm.prank(USER);
        productionRouter.execute(abi.encode(actions, params), block.timestamp);

        assertEq(productionRouter.msgSender(), address(0));
    }

    function test_execute_swapRwaToSyntheticSettlesWrapperAndMintsVFiat() public {
        uint256 amount = 8e18;
        MockToken rwaFiat = new MockToken("RWA Fiat", "RWA", 18);
        bytes32 wrapper = _key(address(rwaFiat));
        rwaFiat.mint(USER, amount);
        vm.prank(USER);
        rwaFiat.approve(address(router), amount);

        uint256[] memory actions = _actions3(Actions.SWAP, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, wrapper, false, amount);
        params[1] = abi.encode(wrapper, amount);
        params[2] = abi.encode(CCY_A, USER, amount);

        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);

        assertEq(rwaFiat.balanceOf(address(core)), amount);
        assertEq(core.balanceOf(USER, uint256(CCY_A)), amount);
    }

    function test_execute_swapSyntheticToRwaBurnsVFiatAndTakesWrapper() public {
        uint256 amount = 9e18;
        MockToken rwaFiat = new MockToken("RWA Fiat", "RWA", 18);
        bytes32 wrapper = _key(address(rwaFiat));
        core.seedClaim(CCY_A, USER, amount);
        rwaFiat.mint(address(core), amount);
        vm.prank(USER);
        core.approve(address(router), uint256(CCY_A), amount);

        uint256[] memory actions = _actions3(Actions.SWAP, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, wrapper, true, amount);
        params[1] = abi.encode(CCY_A, amount);
        params[2] = abi.encode(wrapper, USER, amount);

        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);

        assertEq(core.balanceOf(USER, uint256(CCY_A)), 0);
        assertEq(rwaFiat.balanceOf(USER), amount);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Primitive stubs                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_expand_decodesThenRevertsStub() public {
        _expectStub(Actions.EXPAND, abi.encode(CCY_A, 1));
    }

    function test_contract_decodesThenRevertsStub() public {
        _expectStub(Actions.CONTRACT, abi.encode(CCY_A, 1));
    }

    function test_swap_decodesThenRevertsStub() public {
        _expectStub(Actions.SWAP, abi.encode(CCY_A, _key(address(0x1234)), true, 1));
    }

    function test_modifyLiquidity_decodesThenRevertsStub() public {
        _expectStub(Actions.MODIFY_LIQUIDITY, abi.encode(CCY_A, _key(address(0x1234)), int256(1), USER));
    }

    function test_claim_decodesThenRevertsStub() public {
        _expectStub(Actions.CLAIM, abi.encode(CCY_A, 1));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  Action surface freeze                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_actions_snapshotFreeze() public {
        vm.snapshotValue("Actions.EXPAND", Actions.EXPAND);
        vm.snapshotValue("Actions.CONTRACT", Actions.CONTRACT);
        vm.snapshotValue("Actions.SWAP", Actions.SWAP);
        vm.snapshotValue("Actions.MODIFY_LIQUIDITY", Actions.MODIFY_LIQUIDITY);
        vm.snapshotValue("Actions.CLAIM", Actions.CLAIM);
        vm.snapshotValue("Actions.SETTLE_ALL", Actions.SETTLE_ALL);
        vm.snapshotValue("Actions.TAKE_ALL", Actions.TAKE_ALL);
    }

    function test_actions_goldenParamsEncoding() public {
        // Literal ABI words freeze tuple order independently of `abi.encode`.
        bytes memory pair = hex"0000000000000000000000000000000000000000000000000000000000000011"
            hex"0000000000000000000000000000000000000000000000000000000000000022";
        _decode(Actions.EXPAND, pair);
        assertEq(decoder.lastCcy(), bytes32(uint256(0x11)));
        assertEq(decoder.lastAmount(), 0x22);

        _decode(Actions.CONTRACT, pair);
        assertEq(decoder.lastCcy(), bytes32(uint256(0x11)));
        assertEq(decoder.lastAmount(), 0x22);

        bytes memory swapBlob = hex"0000000000000000000000000000000000000000000000000000000000000011"
            hex"0000000000000000000000000000000000000000000000000000000000000033"
            hex"0000000000000000000000000000000000000000000000000000000000000001"
            hex"0000000000000000000000000000000000000000000000000000000000000022";
        _decode(Actions.SWAP, swapBlob);
        assertEq(decoder.lastCcy(), bytes32(uint256(0x11)));
        assertEq(decoder.lastWrapper(), bytes32(uint256(0x33)));
        assertTrue(decoder.lastDirection());
        assertEq(decoder.lastAmount(), 0x22);

        bytes memory modifyBlob = hex"0000000000000000000000000000000000000000000000000000000000000011"
            hex"0000000000000000000000000000000000000000000000000000000000000033"
            hex"0000000000000000000000000000000000000000000000000000000000000003"
            hex"0000000000000000000000000000000000000000000000000000000000001234";
        _decode(Actions.MODIFY_LIQUIDITY, modifyBlob);
        assertEq(decoder.lastCcy(), bytes32(uint256(0x11)));
        assertEq(decoder.lastWrapper(), bytes32(uint256(0x33)));
        assertEq(decoder.lastSharesDelta(), 3);
        assertEq(decoder.lastAddress(), address(0x1234));

        _decode(Actions.CLAIM, pair);
        assertEq(decoder.lastCcy(), bytes32(uint256(0x11)));
        assertEq(decoder.lastAmount(), 0x22);

        _decode(Actions.SETTLE_ALL, pair);
        assertEq(decoder.lastKey(), bytes32(uint256(0x11)));
        assertEq(decoder.lastAmount(), 0x22);
        assertEq(decoder.lastAddress(), address(this));

        bytes memory takeBlob = hex"0000000000000000000000000000000000000000000000000000000000000011"
            hex"0000000000000000000000000000000000000000000000000000000000001234"
            hex"0000000000000000000000000000000000000000000000000000000000000022";
        _decode(Actions.TAKE_ALL, takeBlob);
        assertEq(decoder.lastKey(), bytes32(uint256(0x11)));
        assertEq(decoder.lastAddress(), address(0x1234));
        assertEq(decoder.lastAmount(), 0x22);
    }

    function test_takeAll_mapsRecipientSentinels() public {
        _decode(Actions.TAKE_ALL, abi.encode(CCY_A, ActionConstants.MSG_SENDER, uint256(0)));
        assertEq(decoder.lastAddress(), address(this));

        _decode(Actions.TAKE_ALL, abi.encode(CCY_A, ActionConstants.ADDRESS_THIS, uint256(0)));
        assertEq(decoder.lastAddress(), address(decoder));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Quotes and reverts                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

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

        assertEq(quoted, amount);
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
        params[2] = abi.encode(CCY_A, USER, amount);
        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);

        assertEq(core.balanceOf(USER, uint256(CCY_A)), quoted);
    }

    function test_quoteExactInputSingle_routesEverySingleHopShape() public {
        uint256 amount = 123e18;
        bytes32 wrapper = _key(address(0x1234));

        IViFiRouter.QuoteExactSingleParams memory quoteParams = IViFiRouter.QuoteExactSingleParams({
            ccy: CCY_A, wrapper: bytes32(0), zeroForOne: true, exactAmount: amount
        });
        (uint256 amountOut,) = router.quoteExactInputSingle(quoteParams);
        assertEq(amountOut, amount);

        quoteParams.zeroForOne = false;
        (amountOut,) = router.quoteExactInputSingle(quoteParams);
        assertEq(amountOut, amount);

        quoteParams.wrapper = wrapper;
        quoteParams.zeroForOne = true;
        (amountOut,) = router.quoteExactInputSingle(quoteParams);
        assertEq(amountOut, amount);

        quoteParams.zeroForOne = false;
        (amountOut,) = router.quoteExactInputSingle(quoteParams);
        assertEq(amountOut, amount);
    }

    function test_quoteExactInputSingle_wrapsPrimitiveFailure() public {
        IViFiRouter.QuoteExactSingleParams memory quoteParams =
            IViFiRouter.QuoteExactSingleParams({ccy: CCY_A, wrapper: bytes32(0), zeroForOne: true, exactAmount: 1});

        // A genuine simulation failure surfaces wrapped in QuoterRevert's
        // UnexpectedRevertBytes, carrying the underlying revert data.
        vm.expectRevert(
            abi.encodeWithSelector(
                QuoterRevert.UnexpectedRevertBytes.selector, abi.encodeWithSelector(Errors.VFR__NotImplemented.selector)
            )
        );
        productionRouter.quoteExactInputSingle(quoteParams);
    }

    function test_constructor_revertsOnZeroCore() public {
        vm.expectRevert(Errors.VFR__ZeroCore.selector);
        new ViFiRouter(IViFiCore(address(0)), address(usdc));
    }

    function test_constructor_revertsOnZeroUsdc() public {
        vm.expectRevert(Errors.VFR__ZeroUsdc.selector);
        new ViFiRouter(IViFiCore(address(core)), address(0));
    }

    function test_execute_revertsOnExpiredDeadline() public {
        vm.warp(100);
        vm.expectRevert(abi.encodeWithSelector(Errors.VFR__DeadlineExpired.selector, 99, 100));
        router.execute("", 99);
    }

    function test_unlockCallback_revertsWhenCallerIsNotCore() public {
        vm.expectRevert(Errors.VFR__NotCore.selector);
        router.unlockCallback("");
    }

    function test_execute_quoteShapedCalldataDecodesAsPlan() public {
        // Quote handling is selected by a transient flag `execute` never sets,
        // so calldata shaped like a quote payload is decoded as a plan (and
        // fails plan-side) instead of reaching the quote path.
        bytes memory quoteShaped = abi.encode(uint256(Actions.EXPAND), abi.encode(CCY_A, uint256(1)), bytes32(0));
        vm.expectRevert();
        router.execute(quoteShaped, block.timestamp);
    }

    function test_execute_revertsOnActionsParamsLengthMismatch() public {
        uint256[] memory actions = new uint256[](1);
        bytes[] memory params = new bytes[](0);
        vm.expectRevert(abi.encodeWithSelector(Errors.VFR__ActionsParamsLengthMismatch.selector, 1, 0));
        router.execute(abi.encode(actions, params), block.timestamp);
    }

    function test_execute_revertsOnUnknownAction() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.VFR__UnknownAction.selector, 99));
        _executeOne(router, 99, "");
    }

    function test_execute_revertsOnTruncatedParams() public {
        vm.expectRevert();
        _executeOne(router, Actions.EXPAND, hex"01");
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

    function test_execute_revertsWhenMaximumInputExceeded() public {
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

    function test_execute_revertsWhenMinimumOutputNotMet() public {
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

    function test_execute_feeOnTransferCreditsReceivedAndFailsUnsettledClose() public {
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

    function test_execute_bubblesRevertingTransferFrom() public {
        RevertingTransferFromToken token = new RevertingTransferFromToken();
        RouterHarness tokenRouter = new RouterHarness(core, address(token));
        token.mint(USER, 10);
        vm.prank(USER);
        token.approve(address(tokenRouter), 10);

        vm.expectRevert(abi.encodeWithSignature("Error(string)", "RevertingTransferFromToken: transfer disabled"));
        vm.prank(USER);
        _executeExpansion(tokenRouter, address(token), 10, 0);
    }

    function test_execute_bubblesRevertingTakeTransfer() public {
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

    function test_execute_reentrantTokenCannotOpenNestedPlan() public {
        ReentrantRouterToken token = new ReentrantRouterToken();
        RouterHarness tokenRouter = new RouterHarness(core, address(token));
        token.setRouter(IViFiRouter(address(tokenRouter)));
        token.mint(USER, 10);
        vm.prank(USER);
        token.approve(address(tokenRouter), 10);

        vm.expectRevert(Errors.VFC__AlreadyUnlocked.selector);
        vm.prank(USER);
        _executeExpansion(tokenRouter, address(token), 10, 0);
        assertEq(token.balanceOf(USER), 10);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Gas and size gates                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_execute_gas() public {
        uint256 amount = 1_000_000;
        _fundAndApproveUsdc(router, amount);
        uint256[] memory actions = _actions3(Actions.EXPAND, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, amount);
        params[1] = abi.encode(_key(address(usdc)), amount);
        params[2] = abi.encode(CCY_A, USER, amount);
        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);
        vm.snapshotGasLastCall("ViFiRouter.execute expansion");
    }

    function test_quoteExactInputSingle_gas() public {
        IViFiRouter.QuoteExactSingleParams memory quoteParams = IViFiRouter.QuoteExactSingleParams({
            ccy: CCY_A, wrapper: bytes32(0), zeroForOne: true, exactAmount: 1_000_000
        });
        router.quoteExactInputSingle(quoteParams);
        vm.snapshotGasLastCall("ViFiRouter.quoteExactInputSingle expansion");
    }

    function test_routerBytecodeSize() public {
        vm.snapshotValue("ViFiRouter bytecode size", address(productionRouter).code.length);
        assertLe(address(productionRouter).code.length, 24_576);
    }

    function _fundAndApproveUsdc(RouterHarness target, uint256 amount) private {
        usdc.mint(USER, amount);
        vm.prank(USER);
        usdc.approve(address(target), amount);
    }

    function _expectStub(uint256 action, bytes memory params) private {
        vm.expectRevert(Errors.VFR__NotImplemented.selector);
        _executeOne(productionRouter, action, params);
    }

    function _decode(uint256 action, bytes memory params) private {
        _executeOne(decoder, action, params);
    }

    /// @dev Wraps one action and its tuple in the router's outer plan encoding.
    function _executeOne(ViFiRouter target, uint256 action, bytes memory actionParams) private {
        uint256[] memory actions = new uint256[](1);
        actions[0] = action;
        bytes[] memory params = new bytes[](1);
        params[0] = actionParams;
        target.execute(abi.encode(actions, params), block.timestamp);
    }

    function _executeExpansion(RouterHarness target, address token, uint256 amount, uint256 minOut) private {
        uint256[] memory actions = _actions3(Actions.EXPAND, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, amount);
        params[1] = abi.encode(_key(token), amount);
        params[2] = abi.encode(CCY_A, USER, minOut);
        target.execute(abi.encode(actions, params), block.timestamp);
    }

    function _executeContraction(RouterHarness target, address token, uint256 amount) private {
        uint256[] memory actions = _actions3(Actions.CONTRACT, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, amount);
        params[1] = abi.encode(CCY_A, amount);
        params[2] = abi.encode(_key(token), USER, amount);
        target.execute(abi.encode(actions, params), block.timestamp);
    }

    function _actions3(uint256 a, uint256 b, uint256 c) private pure returns (uint256[] memory actions) {
        actions = new uint256[](3);
        actions[0] = a;
        actions[1] = b;
        actions[2] = c;
    }

    /// @dev Matches the router's left-padded external-token delta key.
    function _key(address token) private pure returns (bytes32) {
        return bytes32(uint256(uint160(token)));
    }
}
