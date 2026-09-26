// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VARQHook} from "src/hooks/VARQHook.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {ChainlinkRateSource} from "src/oracle/ChainlinkRateSource.sol";
import {VARQMath} from "src/math/VARQMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {Actions} from "v4-periphery/src/libraries/Actions.sol";
import {PathKey} from "v4-periphery/src/libraries/PathKey.sol";
import {QuoterRevert} from "v4-periphery/src/libraries/QuoterRevert.sol";
import {IV4Quoter} from "v4-periphery/src/interfaces/IV4Quoter.sol";
import {IImmutableState} from "v4-periphery/src/interfaces/IImmutableState.sol";
import {IAllowanceTransfer} from "v4-periphery/lib/permit2/src/interfaces/IAllowanceTransfer.sol";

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

    MetaVifi internal core;
    ViFiFactory internal factory;
    VARQHook internal varqHook;
    bytes32 internal id;
    address internal alice = makeAddr("alice");

    function setUp() public override {
        super.setUp();
        address rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED, ORACLE_MAX_AGE));
        core = _deployGovernedCore(RR_MAX);
        core.setFloatStrategy(lp);
        core.setAdapter(
            address(new ERC4626Adapter(address(core), Addresses.USDC, MAX_GAIN_BPS, Addresses.MORPHO_PRIME_USDC))
        );
        factory = _deployFactory(core);
        core.setFactory(address(factory));
        _deployKeeper(core, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), GENESIS_FLOAT);
        core.putFloat(GENESIS_FLOAT);
        vm.stopPrank();

        varqHook = _deployVARQHookFor(core);
        id = keeper.createCurrency(
            ViFiFactory.CurrencyParams({
                code: "NGN",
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

    /// @notice Exact-out through the VARQ pool is D106's stub: the quoter surfaces the core's
    /// `NotImplemented` in both directions, inside v4's `WrappedError`, as its own
    /// `UnexpectedRevertBytes`.
    function test_quoterExactOutReverts() public {
        bytes memory stub = _viaVARQ(core, id, abi.encodeWithSelector(VARQMath.NotImplemented.selector));

        MetaVifi.Currency memory c = core.currency(id);
        // An exact-out path names each hop's INPUT and is walked from the output end: cNGN out of
        // the ssAMM first, then the VARQ pool's exact-out for the FT that hop needs.
        PathKey[] memory path = new PathKey[](2);
        path[0] = _hop(Addresses.USDC, c.varqKey);
        path[1] = _hop(address(c.ft), c.ssammKey);
        vm.expectRevert(abi.encodeWithSelector(QuoterRevert.UnexpectedRevertBytes.selector, stub));
        QUOTER.quoteExactOutput(
            IV4Quoter.QuoteExactParams({exactCurrency: V4Currency.wrap(Addresses.CNGN), path: path, exactAmount: 1e6})
        );

        // USDC out: the VARQ pool is the first hop from the output end.
        path[0] = _hop(Addresses.CNGN, c.ssammKey);
        path[1] = _hop(address(c.ft), c.varqKey);
        vm.expectRevert(abi.encodeWithSelector(QuoterRevert.UnexpectedRevertBytes.selector, stub));
        QUOTER.quoteExactOutput(
            IV4Quoter.QuoteExactParams({exactCurrency: V4Currency.wrap(Addresses.USDC), path: path, exactAmount: 1e6})
        );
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
        MetaVifi.Currency memory c = core.currency(id);
        vm.snapshotValue("MetaVifi bytecode size", address(core).code.length);
        vm.snapshotValue("VifiKeeper bytecode size", address(keeper).code.length);
        vm.snapshotValue("VARQHook bytecode size", address(varqHook).code.length);
        vm.snapshotValue("vpAMMHook bytecode size", address(vpammDoor).code.length);
        vm.snapshotValue("ssAMMHook bytecode size", address(c.ssammKey.hooks).code.length);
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
        MetaVifi.Currency memory c = core.currency(id);
        path = new PathKey[](2);
        path[0] = _hop(address(c.ft), c.varqKey);
        path[1] = _hop(Addresses.CNGN, c.ssammKey);
        (cIn, cOut) = (V4Currency.wrap(Addresses.USDC), V4Currency.wrap(Addresses.CNGN));
    }

    /// @dev cNGN to USDC: the ssAMM to FT, then the VARQ pool to USDC.
    function _reverse() internal view returns (V4Currency cIn, PathKey[] memory path, V4Currency cOut) {
        MetaVifi.Currency memory c = core.currency(id);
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
        b.coreUsdc = IERC20(Addresses.USDC).balanceOf(address(core));
        b.sU = core.currency(id).sU;
        b.coreFt = IERC20(b.tokens[2]).balanceOf(address(core));
        b.zF = core.currency(id).zF;
        b.coreCngn = IERC20(Addresses.CNGN).balanceOf(address(core));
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
            IERC20(b.tokens[2]).balanceOf(address(core)) - b.coreFt,
            core.currency(id).zF - b.zF,
            "the core's FT is Z_F's"
        );
        assertEq(IERC20(Addresses.CNGN).balanceOf(address(core)), b.coreCngn, "the core holds no cNGN from the trade");
        // The core's USDC moves by exactly what its S_U book records (gamma = 0).
        uint256 coreUsdcNow = IERC20(Addresses.USDC).balanceOf(address(core));
        uint256 sUNow = core.currency(id).sU;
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
        (t[0], t[1], t[2]) = (Addresses.USDC, Addresses.CNGN, address(core.currency(id).ft));
    }

    /// @dev Every contract a trade passes through that must end it holding what it began with:
    /// the stock router, both hooks, the keeper, the vpAMM door and the factory.
    function _bystanders() internal view returns (address[] memory b) {
        b = new address[](6);
        b[0] = Addresses.UNIVERSAL_ROUTER;
        b[1] = address(varqHook);
        b[2] = address(core.currency(id).ssammKey.hooks);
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
