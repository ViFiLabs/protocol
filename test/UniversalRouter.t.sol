// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {aycValueOf, deployableIdleOf, idleFloorOf} from "test/utils/AycViews.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VARQHook} from "src/hooks/VARQHook.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {Actions} from "v4-periphery/src/libraries/Actions.sol";
import {PathKey} from "v4-periphery/src/libraries/PathKey.sol";
import {QuoterRevert} from "v4-periphery/src/libraries/QuoterRevert.sol";
import {IV4Quoter} from "v4-periphery/src/interfaces/IV4Quoter.sol";
import {IImmutableState} from "v4-periphery/src/interfaces/IImmutableState.sol";
import {IV4Router} from "v4-periphery/src/interfaces/IV4Router.sol";
import {IAllowanceTransfer} from "v4-periphery/lib/permit2/src/interfaces/IAllowanceTransfer.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";

/// @notice The one entry point of Uniswap's stock Universal Router this suite drives.
/// @dev Declared here because the universal-router source is not vendored.
interface IUniversalRouter {
    function execute(bytes calldata commands, bytes[] calldata inputs, uint256 deadline) external payable;
}

/// @notice The whole trade (D104): USDC to cNGN and back through Uniswap's stock Universal Router
/// and V4Quoter on Base, each direction a two-hop v4 path in one unlock, the VARQ pool (D107) and
/// the ssAMM. No ViFi router, no test swapper: what an aggregator would send.
contract UniversalRouterTest is ForkFixture {
    /// @dev The universal router's `Commands.V4_SWAP`, restated because its source is not vendored.
    uint8 internal constant V4_SWAP = 0x10;

    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;

    uint256 internal constant USDC_IN = 1_000e6;

    IUniversalRouter internal constant UR = IUniversalRouter(Addresses.UNIVERSAL_ROUTER);
    IV4Quoter internal constant QUOTER = IV4Quoter(Addresses.V4_QUOTER);

    /// @notice The deployed router's `IV4Router.ExactInputParams`.
    /// @dev DECLARED LOCALLY, NOT IMPORTED. The vendored v4-periphery (`363226d`) added
    /// `minHopPriceX36` to this struct (#516, 2026), after the Base Universal Router was deployed;
    /// the deployed router decodes the four-field shape below, and the vendored one encodes a
    /// different tuple.
    struct ExactInputParams {
        V4Currency currencyIn;
        PathKey[] path;
        uint128 amountIn;
        uint128 amountOutMinimum;
    }

    /// @notice The deployed router's `IV4Router.ExactOutputParams`, declared locally for the same
    /// reason as `ExactInputParams`: the vendored struct gained `minHopPriceX36` after the Base
    /// Universal Router was deployed.
    struct ExactOutputParams {
        V4Currency currencyOut;
        PathKey[] path;
        uint128 amountOut;
        uint128 amountInMaximum;
    }

    /// @dev The exact outputs the exact-out tests ask for: 500k cNGN (6 dp), and 100 USDC.
    uint256 internal constant CNGN_OUT = 500_000e6;
    uint256 internal constant USDC_OUT = 100e6;
    uint256 internal constant VENUE_DRAW_IN = 20_000e6;

    /// @dev What a settle-first buyer adds to the quote as `amountInMaximum`: 10 USDC (6 dp).
    uint256 internal constant MAXIMUM_SLIPPAGE_USDC = 10e6;

    /// @dev The revert string Circle's USDC gives a transfer above the sender's balance.
    bytes internal constant USDC_EXCEEDS_BALANCE = bytes("ERC20: transfer amount exceeds balance");

    /// @dev The balances and books `_assertTrade` compares against, read before the trade.
    struct TradeSnapshot {
        address[] tokens;
        address[] bystanders;
        uint256[] held;
        uint256 inBefore;
        uint256 coreUsdc;
        uint256 sU;
        uint256 coreFt;
        uint256 zF;
        uint256 coreCngn;
    }

    MetaVifi internal metaVifi;
    ViFiFactory internal factory;
    VARQHook internal varqHook;
    bytes32 internal id;
    address internal alice = makeAddr("alice");

    function setUp() public override {
        super.setUp();
        address rateSource = _gateFor("NGN");
        metaVifi = _deployGovernedCore(RR_MAX);
        metaVifi.setVault(lp);
        metaVifi.listAdapter(
            address(new ERC4626Adapter(address(metaVifi), Addresses.USDC, Addresses.MORPHO_PRIME_USDC)),
            DataTypes.AdmissionParams(
                type(uint256).max, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), GENESIS_FLOAT);
        metaVifi.putFloat(GENESIS_FLOAT);
        vm.stopPrank();

        varqHook = _deployVARQHookFor(metaVifi);
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(SSAMM_A)),
                varqHook: address(varqHook),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );

        fundUSDC(alice, 1_000_000e6);
        _approveThroughPermit2(Addresses.USDC);
        _approveThroughPermit2(Addresses.CNGN);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         The routers                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Both stock contracts answer the PoolManager every ViFi pool lives in.
    function test_routersAnswerThePoolManager() public view {
        assertEq(address(IImmutableState(address(UR)).poolManager()), Addresses.POOL_MANAGER, "router");
        assertEq(address(QUOTER.poolManager()), Addresses.POOL_MANAGER, "quoter");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Swaps                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice USDC in, cNGN out, in one `V4_SWAP`: `[SWAP_EXACT_IN, SETTLE_ALL, TAKE_ALL]`. Alice
    /// gets exactly the quoter's figure, pays exactly the input, and nothing lands anywhere but the
    /// core's books.
    function test_usdcToCngnInOneUnlock() public {
        (V4Currency cIn, PathKey[] memory path, V4Currency cOut) = _forward();
        uint256 quoted = _quote(cIn, path, USDC_IN);
        _assertTrade(cIn, path, cOut, USDC_IN, quoted, false);
    }

    /// @notice cNGN in, USDC out, the same way: the ssAMM, then the VARQ pool's contraction.
    function test_cngnToUsdcInOneUnlock() public {
        uint256 cngnIn = _buyCngn();
        (V4Currency cIn, PathKey[] memory path, V4Currency cOut) = _reverse();
        uint256 quoted = _quote(cIn, path, cngnIn);
        _assertTrade(cIn, path, cOut, cngnIn, quoted, false);
    }

    /// @notice Review Focus 1: the swapper's input paid into the PoolManager BEFORE the swap,
    /// `[SETTLE(payerIsUser), SWAP_EXACT_IN, TAKE_ALL]`, trades to the same wei as the swap-first
    /// order. The VARQ hook takes the core's input out of the PoolManager mid-swap, so this is the
    /// order that works whatever the PoolManager's own balance of the input token.
    function test_settleFirstOrderAlsoWorks() public {
        (V4Currency cIn, PathKey[] memory path, V4Currency cOut) = _forward();
        uint256 quoted = _quote(cIn, path, USDC_IN);
        _assertTrade(cIn, path, cOut, USDC_IN, quoted, true);

        uint256 cngnIn = IERC20(Addresses.CNGN).balanceOf(alice);
        (cIn, path, cOut) = _reverse();
        quoted = _quote(cIn, path, cngnIn);
        _assertTrade(cIn, path, cOut, cngnIn, quoted, true);
    }

    /// @notice The quoter's exact-in figure is the executed output to the wei, both directions,
    /// and the swap-first and settle-first orders agree with each other.
    function test_quoterMatchesExecutionExactIn() public {
        (V4Currency cIn, PathKey[] memory path, V4Currency cOut) = _forward();
        uint256 quotedFwd = _quote(cIn, path, USDC_IN);
        uint256 snap = vm.snapshotState();
        uint256 settleFirst = _trade(cIn, path, cOut, USDC_IN, 0, true);
        vm.revertToState(snap);
        uint256 cngnOut = _trade(cIn, path, cOut, USDC_IN, 0, false);
        assertGt(cngnOut, 0, "not vacuous");
        assertEq(cngnOut, quotedFwd, "forward: quote == execution");
        assertEq(settleFirst, cngnOut, "forward: order-independent");

        (cIn, path, cOut) = _reverse();
        uint256 quotedRev = _quote(cIn, path, cngnOut);
        uint256 usdcOut = _trade(cIn, path, cOut, cngnOut, 0, false);
        assertGt(usdcOut, 0, "not vacuous");
        assertEq(usdcOut, quotedRev, "reverse: quote == execution");
        assertLe(usdcOut, USDC_IN, "a round trip pays no profit");
    }

    /// @notice Exact-out through the VARQ pool (D120-D126): the stock V4Quoter's exact-out quote is
    /// what execution charges, to the wei, in both directions, and the output is exact. Each hop of
    /// an exact-out path names its INPUT and the path is walked from the output end.
    function test_quoterMatchesExecutionExactOut() public {
        (PathKey[] memory path, V4Currency cIn, V4Currency cOut) = _forwardOut();
        uint256 quotedFwd = _quoteOut(cOut, path, CNGN_OUT);
        assertGt(quotedFwd, 0, "not vacuous");
        uint256 paidFwd = _tradeOut(cIn, path, cOut, CNGN_OUT, quotedFwd);
        assertEq(paidFwd, quotedFwd, "forward: quote == execution");

        (path, cIn, cOut) = _reverseOut();
        uint256 quotedRev = _quoteOut(cOut, path, USDC_OUT);
        assertGt(quotedRev, 0, "not vacuous");
        uint256 paidRev = _tradeOut(cIn, path, cOut, USDC_OUT, quotedRev);
        assertEq(paidRev, quotedRev, "reverse: quote == execution");
    }

    /// @notice D110 as amended 2026-09-27: with every idle dollar in the AYC venue, a USDC exit
    /// through the stock router draws the venue, and V4Quoter, which runs the same path, still
    /// quotes it to the wei, exact-in and exact-out.
    function test_quoterMatchesExecutionWhenTheVenuePays() public {
        // The buy is sized so the exit below pays more than the buffer floor, which stays idle.
        (V4Currency cInBuy, PathKey[] memory pathBuy, V4Currency cOutBuy) = _forward();
        uint256 cngnIn = _trade(cInBuy, pathBuy, cOutBuy, VENUE_DRAW_IN, 0, false);
        uint256 floor_ = idleFloorOf(metaVifi);
        metaVifi.deployIdle(metaVifi.adapters(0), deployableIdleOf(metaVifi));
        assertEq(IERC20(Addresses.USDC).balanceOf(address(metaVifi)), floor_, "not vacuous: only the floor is idle");
        uint256 venueBefore = aycValueOf(metaVifi);

        (V4Currency cIn, PathKey[] memory path, V4Currency cOut) = _reverse();
        uint256 quotedIn = _quote(cIn, path, cngnIn / 2);
        uint256 usdcOut = _trade(cIn, path, cOut, cngnIn / 2, 0, false);
        assertGt(usdcOut, floor_, "not vacuous: the exit pays more than the idle USDC");
        assertEq(usdcOut, quotedIn, "exact-in: quote == execution");
        assertLt(aycValueOf(metaVifi), venueBefore, "and the venue paid it");

        venueBefore = aycValueOf(metaVifi);
        (path, cIn, cOut) = _reverseOut();
        uint256 quotedOut = _quoteOut(cOut, path, USDC_OUT);
        uint256 paid = _tradeOut(cIn, path, cOut, USDC_OUT, quotedOut);
        assertEq(paid, quotedOut, "exact-out: quote == execution");
        assertLt(aycValueOf(metaVifi), venueBefore, "and the venue paid it");
    }

    /// @notice One `SWAP_EXACT_OUT` from alice through the stock router, USDC to exactly `CNGN_OUT`
    /// cNGN, with `amountInMaximum` set to the quote: the swap pays alice exactly the output, takes
    /// exactly the quote, leaves every bystander where it was, and the only FT the core gains is
    /// what `Z_F` books (D120).
    function test_swapExactOutThroughTheUniversalRouter() public {
        (PathKey[] memory path, V4Currency cIn, V4Currency cOut) = _forwardOut();
        uint256 quoted = _quoteOut(cOut, path, CNGN_OUT);
        address[] memory tokens = _tokens();
        address[] memory bystanders = _bystanders();
        uint256[] memory held = _balances(tokens, bystanders);
        uint256 coreFt = IERC20(tokens[2]).balanceOf(address(metaVifi));
        uint256 zF = metaVifi.currency(id).zF;
        uint256 cngnBefore = IERC20(Addresses.CNGN).balanceOf(alice);

        uint256 paid = _tradeOut(cIn, path, cOut, CNGN_OUT, quoted);

        assertEq(paid, quoted, "alice paid the quote");
        assertEq(IERC20(Addresses.CNGN).balanceOf(alice) - cngnBefore, CNGN_OUT, "and got exactly the output");
        uint256[] memory after_ = _balances(tokens, bystanders);
        for (uint256 i = 0; i < held.length; i++) {
            assertEq(after_[i], held[i], "a bystander's balance moved");
        }
        assertEq(
            IERC20(tokens[2]).balanceOf(address(metaVifi)) - coreFt,
            metaVifi.currency(id).zF - zF,
            "the core's FT is Z_F's"
        );

        // One unit less than the quote cannot buy the output: the router's `amountInMaximum` refuses.
        (path, cIn, cOut) = _forwardOut();
        uint256 quotedAgain = _quoteOut(cOut, path, CNGN_OUT);
        vm.expectRevert(abi.encodeWithSelector(IV4Router.V4TooMuchRequested.selector, quotedAgain - 1, quotedAgain));
        _executeOut(cIn, path, cOut, CNGN_OUT, quotedAgain - 1);
    }

    /// @notice A USDC buy's input is taken out of the PoolManager inside the swap, so the router guide tells a
    /// buyer to settle first. With the PoolManager one raw unit short of the input, the swap-first exact-out
    /// route reverts and the stock quoter reverts with it, while the route the guide gives (settle
    /// `amountInMaximum`, swap, take the output, take back the unused USDC) completes and charges the quote.
    /// The swap-first route clears with the PoolManager holding exactly the input.
    function test_swapExactOutUsdcBuy_revertsSwapFirstWhenThePoolManagerIsOneUnitShortAndSettleFirstWithRefundClears()
        public
    {
        (PathKey[] memory path, V4Currency cIn, V4Currency cOut) = _forwardOut();
        uint256 quoted = _quoteOut(cOut, path, CNGN_OUT);
        assertGt(quoted, 0, "not vacuous");
        uint256 usdcMaximum = quoted + MAXIMUM_SLIPPAGE_USDC;

        // The PoolManager holds exactly the input: the swap-first route clears
        uint256 snapshot = vm.snapshotState();
        deal(Addresses.USDC, Addresses.POOL_MANAGER, quoted);
        assertEq(_tradeOut(cIn, path, cOut, CNGN_OUT, quoted), quoted, "swap first clears with exactly the input");
        vm.revertToState(snapshot);

        // One raw unit less than the input: the swap-first route and the quote both revert on the token's balance
        deal(Addresses.USDC, Addresses.POOL_MANAGER, quoted - 1);
        (bool swapOk, bytes memory swapRefusal) =
            address(this).call(abi.encodeCall(this.executeOutExternal, (cIn, path, cOut, CNGN_OUT, quoted)));
        assertFalse(swapOk, "swap first reverts one unit short");
        assertTrue(_containsBytes(swapRefusal, USDC_EXCEEDS_BALANCE), "on the token's balance check");
        (bool quoteOk, bytes memory quoteRefusal) =
            address(this).call(abi.encodeCall(this.quoteOutExternal, (cOut, path, CNGN_OUT)));
        assertFalse(quoteOk, "the quote reverts in the same state");
        assertTrue(_containsBytes(quoteRefusal, USDC_EXCEEDS_BALANCE), "on the token's balance check");

        // Settle the maximum first, swap, take the output, take back the unused USDC: the same state clears
        uint256 usdcBefore = IERC20(Addresses.USDC).balanceOf(alice);
        uint256 cngnBefore = IERC20(Addresses.CNGN).balanceOf(alice);
        _executeOutSettleFirst(cIn, path, cOut, CNGN_OUT, usdcMaximum);
        assertEq(IERC20(Addresses.CNGN).balanceOf(alice) - cngnBefore, CNGN_OUT, "exactly the output");
        assertEq(usdcBefore - IERC20(Addresses.USDC).balanceOf(alice), quoted, "the unused USDC came back");
    }

    /// @notice The stock quoter runs the swap before anything settles, so an exact-in USDC buy's quote takes its
    /// input out of the PoolManager just as the swap-first route does. With the PoolManager one raw unit short
    /// of the input, the exact-in quote and the swap-first route both revert, while settling the exact USDC
    /// amount first completes in the same state and pays the quote read before. The quote clears with the
    /// PoolManager holding exactly the input.
    function test_quoteExactInUsdcBuy_revertsWhenThePoolManagerIsOneUnitShortAndSettleFirstClears() public {
        (V4Currency cIn, PathKey[] memory path, V4Currency cOut) = _forward();
        uint256 quoted = _quote(cIn, path, USDC_IN);
        assertGt(quoted, 0, "not vacuous");

        // The PoolManager holds exactly the input: the quote clears and reads the same output
        uint256 snapshot = vm.snapshotState();
        deal(Addresses.USDC, Addresses.POOL_MANAGER, USDC_IN);
        assertEq(_quote(cIn, path, USDC_IN), quoted, "the quote clears with exactly the input");
        vm.revertToState(snapshot);

        // One raw unit less than the input: the quote and the swap-first route both revert on the token's balance
        deal(Addresses.USDC, Addresses.POOL_MANAGER, USDC_IN - 1);
        (bool quoteOk, bytes memory quoteRefusal) =
            address(this).call(abi.encodeCall(this.quoteInExternal, (cIn, path, USDC_IN)));
        assertFalse(quoteOk, "the exact-in quote reverts one unit short");
        assertTrue(_containsBytes(quoteRefusal, USDC_EXCEEDS_BALANCE), "on the token's balance check");
        (bool swapOk, bytes memory swapRefusal) =
            address(this).call(abi.encodeCall(this.executeInExternal, (cIn, path, cOut, USDC_IN, quoted, false)));
        assertFalse(swapOk, "swap first reverts one unit short");
        assertTrue(_containsBytes(swapRefusal, USDC_EXCEEDS_BALANCE), "on the token's balance check");

        // Settle the exact USDC amount first, swap, take the output: the same state clears at the earlier quote
        uint256 usdcBefore = IERC20(Addresses.USDC).balanceOf(alice);
        uint256 cngnBefore = IERC20(Addresses.CNGN).balanceOf(alice);
        _execute(cIn, path, cOut, USDC_IN, quoted, true);
        assertEq(IERC20(Addresses.CNGN).balanceOf(alice) - cngnBefore, quoted, "the quoted output");
        assertEq(usdcBefore - IERC20(Addresses.USDC).balanceOf(alice), USDC_IN, "exactly the input");
    }

    function test_expansionExactOut_gas() public {
        (PathKey[] memory path, V4Currency cIn, V4Currency cOut) = _forwardOut();
        _executeOut(cIn, path, cOut, CNGN_OUT, type(uint128).max);
        vm.snapshotGasLastCall("UR usdc to exact cNGN");
    }

    function test_contractionExactOut_gas() public {
        _buyCngn();
        (PathKey[] memory path, V4Currency cIn, V4Currency cOut) = _reverseOut();
        _executeOut(cIn, path, cOut, USDC_OUT, type(uint128).max);
        vm.snapshotGasLastCall("UR cNGN to exact usdc");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Gas and bytecode                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_expansion_gas() public {
        (V4Currency cIn, PathKey[] memory path, V4Currency cOut) = _forward();
        _execute(cIn, path, cOut, USDC_IN, 0, false);
        vm.snapshotGasLastCall("UR usdc to cNGN");
    }

    function test_contraction_gas() public {
        uint256 cngnIn = _buyCngn();
        (V4Currency cIn, PathKey[] memory path, V4Currency cOut) = _reverse();
        _execute(cIn, path, cOut, cngnIn, 0, false);
        vm.snapshotGasLastCall("UR cNGN to usdc");
    }

    function test_sizes() public {
        DataTypes.Currency memory c = metaVifi.currency(id);
        vm.snapshotValue("MetaVifi bytecode size", CoreProxy.implementationOf(address(metaVifi)).code.length);
        vm.snapshotValue("VifiKeeper bytecode size", address(keeper).code.length);
        // The three hooks are proxies of their beacons, so the sizes recorded are their logics'.
        (,, address vpammLogic_) = vpammDoor.upgradeId();
        vm.snapshotValue("vpAMMHook bytecode size", vpammLogic_.code.length);
        (,, address varqLogic_) = varqHook.upgradeId();
        vm.snapshotValue("VARQHook bytecode size", varqLogic_.code.length);
        (,, address ssammLogic_) = ssAMMHook(address(c.ssammKey.hooks)).upgradeId();
        vm.snapshotValue("ssAMMHook bytecode size", ssammLogic_.code.length);
        vm.snapshotValue("ViFiFactory bytecode size", address(factory).code.length);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev What a wallet does once per token: approve Permit2, then let the router pull through it.
    function _approveThroughPermit2(address token) internal {
        vm.startPrank(alice);
        IERC20(token).approve(Addresses.PERMIT2, type(uint256).max);
        IAllowanceTransfer(Addresses.PERMIT2)
            .approve(token, Addresses.UNIVERSAL_ROUTER, type(uint160).max, uint48(block.timestamp + 1 days));
        vm.stopPrank();
    }

    /// @dev USDC to cNGN: the VARQ pool to FT, then the ssAMM to cNGN.
    function _forward() internal view returns (V4Currency cIn, PathKey[] memory path, V4Currency cOut) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        path = new PathKey[](2);
        path[0] = _hop(address(c.ft), c.varqKey);
        path[1] = _hop(Addresses.CNGN, c.ssammKey);
        (cIn, cOut) = (V4Currency.wrap(Addresses.USDC), V4Currency.wrap(Addresses.CNGN));
    }

    /// @dev cNGN to USDC: the ssAMM to FT, then the VARQ pool to USDC.
    function _reverse() internal view returns (V4Currency cIn, PathKey[] memory path, V4Currency cOut) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        path = new PathKey[](2);
        path[0] = _hop(address(c.ft), c.ssammKey);
        path[1] = _hop(Addresses.USDC, c.varqKey);
        (cIn, cOut) = (V4Currency.wrap(Addresses.CNGN), V4Currency.wrap(Addresses.USDC));
    }

    function _hop(address next, PoolKey memory key) internal pure returns (PathKey memory) {
        return PathKey({
            intermediateCurrency: V4Currency.wrap(next),
            fee: key.fee,
            tickSpacing: key.tickSpacing,
            hooks: key.hooks,
            hookData: ""
        });
    }

    function _quote(V4Currency cIn, PathKey[] memory path, uint256 amountIn) internal returns (uint256 out) {
        (out,) = QUOTER.quoteExactInput(
            IV4Quoter.QuoteExactParams({exactCurrency: cIn, path: path, exactAmount: uint128(amountIn)})
        );
    }

    /// @dev Alice's cNGN from one forward trade, for the reverse direction to spend.
    function _buyCngn() internal returns (uint256) {
        (V4Currency cIn, PathKey[] memory path, V4Currency cOut) = _forward();
        return _trade(cIn, path, cOut, USDC_IN, 0, false);
    }

    /// @dev USDC to exact cNGN: from the output end, the ssAMM takes FT, then the VARQ pool takes USDC.
    function _forwardOut() internal view returns (PathKey[] memory path, V4Currency cIn, V4Currency cOut) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        path = new PathKey[](2);
        path[0] = _hop(Addresses.USDC, c.varqKey);
        path[1] = _hop(address(c.ft), c.ssammKey);
        (cIn, cOut) = (V4Currency.wrap(Addresses.USDC), V4Currency.wrap(Addresses.CNGN));
    }

    /// @dev cNGN to exact USDC: from the output end, the VARQ pool takes FT, then the ssAMM takes cNGN.
    function _reverseOut() internal view returns (PathKey[] memory path, V4Currency cIn, V4Currency cOut) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        path = new PathKey[](2);
        path[0] = _hop(Addresses.CNGN, c.ssammKey);
        path[1] = _hop(address(c.ft), c.varqKey);
        (cIn, cOut) = (V4Currency.wrap(Addresses.CNGN), V4Currency.wrap(Addresses.USDC));
    }

    function _quoteOut(V4Currency cOut, PathKey[] memory path, uint256 amountOut) internal returns (uint256 amountIn) {
        (amountIn,) = QUOTER.quoteExactOutput(
            IV4Quoter.QuoteExactParams({exactCurrency: cOut, path: path, exactAmount: uint128(amountOut)})
        );
    }

    /// @dev One exact-out `V4_SWAP` from alice, returning what she paid; asserts she got `amountOut`.
    function _tradeOut(V4Currency cIn, PathKey[] memory path, V4Currency cOut, uint256 amountOut, uint256 maxIn)
        internal
        returns (uint256 paid)
    {
        uint256 inBefore = IERC20(V4Currency.unwrap(cIn)).balanceOf(alice);
        uint256 outBefore = IERC20(V4Currency.unwrap(cOut)).balanceOf(alice);
        _executeOut(cIn, path, cOut, amountOut, maxIn);
        assertEq(IERC20(V4Currency.unwrap(cOut)).balanceOf(alice) - outBefore, amountOut, "exact output");
        paid = inBefore - IERC20(V4Currency.unwrap(cIn)).balanceOf(alice);
    }

    /// @dev `[SWAP_EXACT_OUT, SETTLE_ALL, TAKE_ALL]`: the swap runs first, then alice pays at most
    /// `maxIn` and takes exactly `amountOut`.
    function _executeOut(V4Currency cIn, PathKey[] memory path, V4Currency cOut, uint256 amountOut, uint256 maxIn)
        internal
    {
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(
            ExactOutputParams({
                currencyOut: cOut, path: path, amountOut: uint128(amountOut), amountInMaximum: uint128(maxIn)
            })
        );
        params[1] = abi.encode(cIn, maxIn);
        params[2] = abi.encode(cOut, amountOut);
        bytes memory actions =
            abi.encodePacked(uint8(Actions.SWAP_EXACT_OUT), uint8(Actions.SETTLE_ALL), uint8(Actions.TAKE_ALL));
        bytes[] memory inputs = new bytes[](1);
        inputs[0] = abi.encode(actions, params);
        vm.prank(alice);
        UR.execute(abi.encodePacked(V4_SWAP), inputs, block.timestamp);
    }

    /// @dev `[SETTLE(maxIn), SWAP_EXACT_OUT, TAKE_ALL(amountOut), TAKE_ALL(input)]`: alice pays `maxIn` into the
    /// PoolManager first, so the hook's take draws on it, and the last action takes back what the swap left.
    function _executeOutSettleFirst(
        V4Currency cIn,
        PathKey[] memory path,
        V4Currency cOut,
        uint256 amountOut,
        uint256 maxIn
    ) internal {
        bytes[] memory params = new bytes[](4);
        params[0] = abi.encode(cIn, maxIn, true);
        params[1] = abi.encode(
            ExactOutputParams({
                currencyOut: cOut, path: path, amountOut: uint128(amountOut), amountInMaximum: uint128(maxIn)
            })
        );
        params[2] = abi.encode(cOut, amountOut);
        params[3] = abi.encode(cIn, uint256(0));
        bytes memory actions = abi.encodePacked(
            uint8(Actions.SETTLE), uint8(Actions.SWAP_EXACT_OUT), uint8(Actions.TAKE_ALL), uint8(Actions.TAKE_ALL)
        );
        bytes[] memory inputs = new bytes[](1);
        inputs[0] = abi.encode(actions, params);
        vm.prank(alice);
        UR.execute(abi.encodePacked(V4_SWAP), inputs, block.timestamp);
    }

    /// @dev External wrapper, so a revert from the router can be caught.
    function executeOutExternal(
        V4Currency cIn,
        PathKey[] memory path,
        V4Currency cOut,
        uint256 amountOut,
        uint256 maxIn
    ) external {
        _executeOut(cIn, path, cOut, amountOut, maxIn);
    }

    /// @dev External wrapper, so a revert from the quoter can be caught.
    function quoteOutExternal(V4Currency cOut, PathKey[] memory path, uint256 amountOut) external returns (uint256) {
        return _quoteOut(cOut, path, amountOut);
    }

    /// @dev External wrapper, so a revert from the router can be caught.
    function executeInExternal(
        V4Currency cIn,
        PathKey[] memory path,
        V4Currency cOut,
        uint256 amountIn,
        uint256 minOut,
        bool settleFirst
    ) external {
        _execute(cIn, path, cOut, amountIn, minOut, settleFirst);
    }

    /// @dev External wrapper, so a revert from the quoter can be caught.
    function quoteInExternal(V4Currency cIn, PathKey[] memory path, uint256 amountIn) external returns (uint256) {
        return _quote(cIn, path, amountIn);
    }

    /// @dev Whether `needle` appears anywhere in `data`: a revert from the PoolManager wraps the token's own.
    function _containsBytes(bytes memory data, bytes memory needle) internal pure returns (bool) {
        if (needle.length == 0 || data.length < needle.length) return false;
        for (uint256 i = 0; i + needle.length <= data.length; i++) {
            bool same = true;
            for (uint256 j = 0; j < needle.length && same; j++) {
                same = data[i + j] == needle[j];
            }
            if (same) return true;
        }
        return false;
    }

    /// @dev One `V4_SWAP` from alice, returning what she received.
    function _trade(
        V4Currency cIn,
        PathKey[] memory path,
        V4Currency cOut,
        uint256 amountIn,
        uint256 minOut,
        bool settleFirst
    ) internal returns (uint256) {
        uint256 before = IERC20(V4Currency.unwrap(cOut)).balanceOf(alice);
        _execute(cIn, path, cOut, amountIn, minOut, settleFirst);
        return IERC20(V4Currency.unwrap(cOut)).balanceOf(alice) - before;
    }

    /// @dev `settleFirst` pays the input with `SETTLE(payerIsUser)` before the swap; otherwise the
    /// swap runs first and `SETTLE_ALL` pays after it. `TAKE_ALL` delivers the output to alice.
    function _execute(
        V4Currency cIn,
        PathKey[] memory path,
        V4Currency cOut,
        uint256 amountIn,
        uint256 minOut,
        bool settleFirst
    ) internal {
        bytes memory swap = abi.encode(
            ExactInputParams({
                currencyIn: cIn, path: path, amountIn: uint128(amountIn), amountOutMinimum: uint128(minOut)
            })
        );
        bytes memory actions;
        bytes[] memory params = new bytes[](3);
        if (settleFirst) {
            actions = abi.encodePacked(uint8(Actions.SETTLE), uint8(Actions.SWAP_EXACT_IN), uint8(Actions.TAKE_ALL));
            params[0] = abi.encode(cIn, amountIn, true);
            params[1] = swap;
        } else {
            actions = abi.encodePacked(uint8(Actions.SWAP_EXACT_IN), uint8(Actions.SETTLE_ALL), uint8(Actions.TAKE_ALL));
            params[0] = swap;
            params[1] = abi.encode(cIn, amountIn);
        }
        params[2] = abi.encode(cOut, minOut);

        bytes[] memory inputs = new bytes[](1);
        inputs[0] = abi.encode(actions, params);
        vm.prank(alice);
        UR.execute(abi.encodePacked(V4_SWAP), inputs, block.timestamp);
    }

    /// @dev One trade with `minOut` set to the quote, asserting alice's exact in and out, the
    /// router and every other ViFi contract untouched, and the core's own movement exactly what its
    /// books record: USDC by `S_U`, FT by `Z_F` (D111's exit sweep), cNGN not at all.
    function _assertTrade(
        V4Currency cIn,
        PathKey[] memory path,
        V4Currency cOut,
        uint256 amountIn,
        uint256 quoted,
        bool settleFirst
    ) internal {
        address tIn = V4Currency.unwrap(cIn);
        TradeSnapshot memory b = _snapshotTrade(tIn);

        uint256 got = _trade(cIn, path, cOut, amountIn, quoted, settleFirst);

        assertGt(got, 0, "not vacuous");
        assertEq(got, quoted, "alice got the quoter's figure to the wei");
        assertEq(b.inBefore - IERC20(tIn).balanceOf(alice), amountIn, "alice paid exactly the input");
        _assertBooks(b, tIn, amountIn, got);
    }

    /// @dev What `_assertTrade` compares against, read before the trade. Held in memory because the
    /// optimizer-off, `viaIR`-off build `forge coverage` compiles with cannot reach this many locals.
    function _snapshotTrade(address tIn) internal view returns (TradeSnapshot memory b) {
        b.tokens = _tokens();
        b.bystanders = _bystanders();
        b.held = _balances(b.tokens, b.bystanders);
        b.inBefore = IERC20(tIn).balanceOf(alice);
        b.coreUsdc = IERC20(Addresses.USDC).balanceOf(address(metaVifi));
        b.sU = metaVifi.currency(id).sU;
        b.coreFt = IERC20(b.tokens[2]).balanceOf(address(metaVifi));
        b.zF = metaVifi.currency(id).zF;
        b.coreCngn = IERC20(Addresses.CNGN).balanceOf(address(metaVifi));
    }

    /// @dev `_assertTrade`'s after-the-trade half: bystanders untouched, the core's FT and USDC
    /// moved by exactly what its books record, and no cNGN kept.
    function _assertBooks(TradeSnapshot memory b, address tIn, uint256 amountIn, uint256 got) internal view {
        uint256[] memory after_ = _balances(b.tokens, b.bystanders);
        for (uint256 i = 0; i < b.held.length; i++) {
            assertEq(after_[i], b.held[i], "a bystander's balance moved");
        }
        // FT the core keeps is D111's exit sweep, booked to Z_F to the wei.
        assertEq(
            IERC20(b.tokens[2]).balanceOf(address(metaVifi)) - b.coreFt,
            metaVifi.currency(id).zF - b.zF,
            "the core's FT is Z_F's"
        );
        assertEq(
            IERC20(Addresses.CNGN).balanceOf(address(metaVifi)), b.coreCngn, "the core holds no cNGN from the trade"
        );
        // The core's USDC moves by exactly what its S_U book records (gamma = 0).
        uint256 coreUsdcNow = IERC20(Addresses.USDC).balanceOf(address(metaVifi));
        uint256 sUNow = metaVifi.currency(id).sU;
        if (tIn == Addresses.USDC) {
            assertEq(coreUsdcNow - b.coreUsdc, amountIn, "the core holds the input");
            assertEq(sUNow - b.sU, amountIn, "S_U records it");
        } else {
            assertEq(b.coreUsdc - coreUsdcNow, got, "the core paid the output");
            assertEq(b.sU - sUNow, got, "S_U records it");
        }
    }

    function _tokens() internal view returns (address[] memory t) {
        t = new address[](3);
        (t[0], t[1], t[2]) = (Addresses.USDC, Addresses.CNGN, address(metaVifi.currency(id).ft));
    }

    /// @dev Every contract a trade passes through that must end it holding what it began with:
    /// the stock router, both hooks, the keeper, the vpAMM door and the factory.
    function _bystanders() internal view returns (address[] memory b) {
        b = new address[](6);
        b[0] = Addresses.UNIVERSAL_ROUTER;
        b[1] = address(varqHook);
        b[2] = address(metaVifi.currency(id).ssammKey.hooks);
        b[3] = address(keeper);
        b[4] = address(vpammDoor);
        b[5] = address(factory);
    }

    function _balances(address[] memory tokens, address[] memory who) internal view returns (uint256[] memory out) {
        out = new uint256[](tokens.length * who.length);
        for (uint256 i = 0; i < tokens.length; i++) {
            for (uint256 j = 0; j < who.length; j++) {
                out[i * who.length + j] = IERC20(tokens[i]).balanceOf(who[j]);
            }
        }
    }
}
