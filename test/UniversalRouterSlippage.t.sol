// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IV4Quoter} from "v4-periphery/src/interfaces/IV4Quoter.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {Actions} from "v4-periphery/src/libraries/Actions.sol";
import {PathKey} from "v4-periphery/src/libraries/PathKey.sol";
import {IAllowanceTransfer} from "v4-periphery/lib/permit2/src/interfaces/IAllowanceTransfer.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VARQHook} from "src/hooks/VARQHook.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {IUniversalRouter} from "test/UniversalRouter.t.sol";

/// @notice Pins the two facts that `script/README.md` rests on when it tells a trader to set a trade's
/// minimum from a quote read before the trade and never from the oracle rate. A minimum set from the
/// oracle rate lets a same-block front-run take a buy's vpAMM premium through the stock Universal Router,
/// and it reverts an honest sell. A minimum set from the quote stops the front-run and lets the sell
/// through. This documents behaviour the code already has; it is not a regression test of a code fix.
/// @dev The fixture is `UniversalRouterTest`'s, registered at a fee of 20 bps, with the attacker trading
/// through `TestSwapper` around the victim's router trade
contract UniversalRouterSlippageTest is ForkFixture {
    uint8 internal constant V4_SWAP = 0x10;

    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant GAMMA_20_BPS = 0.002e18;

    uint256 internal constant BPS = 10_000;
    uint256 internal constant SLIPPAGE_BPS = 100; // the trader's own limit: 1%
    uint256 internal constant VICTIM_USDC = 5_000e6;
    uint256 internal constant FRONT_RUN_USDC = 15_000e6;
    uint256 internal constant SELL_USDC = 1_000e6;

    bytes4 internal constant V4_TOO_LITTLE_RECEIVED = bytes4(keccak256("V4TooLittleReceived(uint256,uint256)"));

    // The figures at the pinned fork block, rounded: the front-run costs the victim 171 bps of the quote and
    // earns the attacker about 24.46 USDC. The tolerances leave room for a one-unit move in the pools
    uint256 internal constant EXPECTED_LOSS_BPS = 171;
    uint256 internal constant LOSS_BPS_TOLERANCE = 5;
    uint256 internal constant EXPECTED_PROFIT = 24.46e6; // USDC 6 dp
    uint256 internal constant PROFIT_TOLERANCE = 1e6; // USDC 6 dp
    uint256 internal constant EXPECTED_BUY_QUOTE = 6_951_852.8e6; // cNGN 6 dp, for 5,000 USDC
    uint256 internal constant EXPECTED_SELL_QUOTE = 996.0e6; // USDC 6 dp, for the cNGN 1,000 USDC bought
    uint256 internal constant QUOTE_TOLERANCE = 0.001e18; // 0.1%

    IUniversalRouter internal constant UR = IUniversalRouter(Addresses.UNIVERSAL_ROUTER);
    IV4Quoter internal constant QUOTER = IV4Quoter(Addresses.V4_QUOTER);

    /// @dev The deployed router's four-field shape; the vendored struct has gained a field since
    struct ExactInputParams {
        V4Currency currencyIn;
        PathKey[] path;
        uint128 amountIn;
        uint128 amountOutMinimum;
    }

    MetaVifi internal metaVifi;
    bytes32 internal id;
    address internal alice = makeAddr("alice");
    TestSwapper internal attacker;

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
        ViFiFactory factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), GENESIS_FLOAT);
        metaVifi.putFloat(GENESIS_FLOAT);
        vm.stopPrank();

        VARQHook varqHook = _deployVARQHookFor(metaVifi);
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA_20_BPS,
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

        attacker = new TestSwapper(Addresses.POOL_MANAGER, address(metaVifi));
        fundUSDC(alice, 1_000_000e6);
        _approveThroughPermit2(Addresses.USDC);
        _approveThroughPermit2(Addresses.CNGN);
    }

    /// @dev A buy with its minimum set from the oracle rate: the front-run goes through and takes the vpAMM
    /// premium, beyond the trader's 1% limit, while the same front-run against a minimum set from the quote
    /// makes the router refuse the trade
    function test_buy_oracleRateMinimumLetsAFrontRunTakeThePremiumAndAQuoteMinimumStopsIt() public {
        (V4Currency cIn, PathKey[] memory path, V4Currency cOut) = _forward();
        uint256 quoted = _quote(cIn, path, VICTIM_USDC);
        uint256 oracleMin = VICTIM_USDC * _oR(metaVifi, id) / 1e18 * (BPS - SLIPPAGE_BPS) / BPS;
        uint256 quoteMin = quoted * (BPS - SLIPPAGE_BPS) / BPS;
        // The street price in FT per USD sits above the oracle rate, by the premium the genesis book carries
        assertGt(_dMark(metaVifi, id), _oR(metaVifi, id), "the street price is above the oracle rate");
        assertLt(oracleMin, quoteMin, "the oracle-rate minimum is below the quote minimum");

        uint256 snapshot = vm.snapshotState();
        fundUSDC(address(attacker), FRONT_RUN_USDC);
        attacker.expansion(id, FRONT_RUN_USDC, address(attacker));
        (bool ok, bytes memory refusal) =
            address(this).call(abi.encodeCall(this.externalTrade, (cIn, path, cOut, VICTIM_USDC, quoteMin)));
        assertFalse(ok, "the quote-based minimum refuses the front-run trade");
        _assertTooLittleReceived(refusal, quoteMin);
        vm.revertToState(snapshot);

        fundUSDC(address(attacker), FRONT_RUN_USDC);
        uint256 attackerFt = attacker.expansion(id, FRONT_RUN_USDC, address(attacker));
        uint256 victimOut = _trade(cIn, path, cOut, VICTIM_USDC, oracleMin);
        uint256 back = attacker.contraction(id, attackerFt * 9_999 / 10_000, address(attacker));

        uint256 lossBps = (quoted - victimOut) * BPS / quoted;
        emit log_named_decimal_uint("honest cNGN out (quote)          ", quoted, 6);
        emit log_named_decimal_uint("oracle-rate minimum, 1%          ", oracleMin, 6);
        emit log_named_decimal_uint("victim cNGN out, front-run       ", victimOut, 6);
        emit log_named_uint("victim loss, bps of the quote        ", lossBps);
        emit log_named_decimal_int("attacker PnL (USDC)                ", int256(back) - int256(FRONT_RUN_USDC), 6);

        assertGe(victimOut, oracleMin, "the oracle-rate minimum let the trade through");
        assertLt(victimOut, quoteMin, "the trader lost more than its own limit");
        assertGt(lossBps, SLIPPAGE_BPS, "the loss is beyond the trader's limit");
        assertApproxEqAbs(lossBps, EXPECTED_LOSS_BPS, LOSS_BPS_TOLERANCE, "the loss is the measured one");
        assertGt(back, FRONT_RUN_USDC, "the front-run is profitable");
        assertApproxEqAbs(back, FRONT_RUN_USDC + EXPECTED_PROFIT, PROFIT_TOLERANCE, "the profit is the measured one");
        assertApproxEqRel(quoted, EXPECTED_BUY_QUOTE, QUOTE_TOLERANCE, "the quote is the measured one");
    }

    /// @dev Without a front-run the quote-based minimum lets an honest buy through at the quote
    function test_buy_aQuoteMinimumLetsAnHonestBuyThrough() public {
        (V4Currency cIn, PathKey[] memory path, V4Currency cOut) = _forward();
        uint256 quoted = _quote(cIn, path, VICTIM_USDC);
        assertEq(_trade(cIn, path, cOut, VICTIM_USDC, quoted * (BPS - SLIPPAGE_BPS) / BPS), quoted, "pays the quote");
    }

    /// @dev A sell with its minimum set from the oracle rate reverts with no attacker, while a minimum set
    /// from the quote lets it through at the quote
    function test_sell_oracleRateMinimumRevertsAnHonestSellAndAQuoteMinimumDoesNot() public {
        (V4Currency cIn, PathKey[] memory path, V4Currency cOut) = _forward();
        uint256 cngnIn = _trade(cIn, path, cOut, SELL_USDC, 0);
        vm.roll(block.number + 1);
        (cIn, path, cOut) = _reverse();
        uint256 quoted = _quote(cIn, path, cngnIn);
        uint256 oracleMin = cngnIn * 1e18 / _oR(metaVifi, id) * (BPS - SLIPPAGE_BPS) / BPS;
        uint256 quoteMin = quoted * (BPS - SLIPPAGE_BPS) / BPS;
        // The oracle-rate minimum asks for more than an honest sell pays: the street price in FT per USD sits
        // above the oracle rate by more than the trader's limit
        assertGt(oracleMin, quoted, "the oracle-rate minimum is above the honest output");

        emit log_named_decimal_uint("honest USDC out (quote)", quoted, 6);
        emit log_named_decimal_uint("oracle-rate minimum, 1%", oracleMin, 6);

        assertApproxEqRel(quoted, EXPECTED_SELL_QUOTE, QUOTE_TOLERANCE, "the quote is the measured one");

        (bool ok, bytes memory refusal) =
            address(this).call(abi.encodeCall(this.externalTrade, (cIn, path, cOut, cngnIn, oracleMin)));
        assertFalse(ok, "the oracle-rate minimum reverts the honest sell");
        _assertTooLittleReceived(refusal, oracleMin);
        assertEq(_trade(cIn, path, cOut, cngnIn, quoteMin), quoted, "the quote-based minimum pays the quote");
    }

    /// @dev The deployed router reverts with the v4 router's `V4TooLittleReceived(minAmountOutReceived,
    /// amountReceived)`: the trader's minimum, and an output below it
    function _assertTooLittleReceived(bytes memory refusal, uint256 minOut) internal view {
        assertEq(bytes4(refusal), V4_TOO_LITTLE_RECEIVED, "the trade failed on the minimum output");
        (uint256 minimum, uint256 received) = this.tooLittleReceived(refusal);
        assertEq(minimum, minOut, "the router names the trader's minimum");
        assertLt(received, minOut, "the output is below it");
    }

    /// @dev The two arguments of a `V4TooLittleReceived` revert, decoded from calldata so the selector can be
    /// skipped
    function tooLittleReceived(bytes calldata refusal) external pure returns (uint256 minimum, uint256 received) {
        (minimum, received) = abi.decode(refusal[4:], (uint256, uint256));
    }

    /// @dev External wrapper, so a revert from the router can be caught
    function externalTrade(V4Currency cIn, PathKey[] memory path, V4Currency cOut, uint256 amountIn, uint256 minOut)
        external
    {
        _trade(cIn, path, cOut, amountIn, minOut);
    }

    function _approveThroughPermit2(address token) internal {
        vm.startPrank(alice);
        IERC20(token).approve(Addresses.PERMIT2, type(uint256).max);
        IAllowanceTransfer(Addresses.PERMIT2)
            .approve(token, Addresses.UNIVERSAL_ROUTER, type(uint160).max, uint48(block.timestamp + 1 days));
        vm.stopPrank();
    }

    /// @dev USDC to cNGN: the VARQ pool to FT, then the ssAMM to cNGN
    function _forward() internal view returns (V4Currency cIn, PathKey[] memory path, V4Currency cOut) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        path = new PathKey[](2);
        path[0] = _hop(address(c.ft), c.varqKey);
        path[1] = _hop(Addresses.CNGN, c.ssammKey);
        (cIn, cOut) = (V4Currency.wrap(Addresses.USDC), V4Currency.wrap(Addresses.CNGN));
    }

    /// @dev cNGN to USDC: the ssAMM to FT, then the VARQ pool to USDC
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

    /// @dev One `V4_SWAP` from alice, `SWAP_EXACT_IN` then `SETTLE_ALL` then `TAKE_ALL`, returning what she
    /// received
    function _trade(V4Currency cIn, PathKey[] memory path, V4Currency cOut, uint256 amountIn, uint256 minOut)
        internal
        returns (uint256)
    {
        uint256 before = IERC20(V4Currency.unwrap(cOut)).balanceOf(alice);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(
            ExactInputParams({
                currencyIn: cIn, path: path, amountIn: uint128(amountIn), amountOutMinimum: uint128(minOut)
            })
        );
        params[1] = abi.encode(cIn, amountIn);
        params[2] = abi.encode(cOut, minOut);
        bytes memory actions =
            abi.encodePacked(uint8(Actions.SWAP_EXACT_IN), uint8(Actions.SETTLE_ALL), uint8(Actions.TAKE_ALL));
        bytes[] memory inputs = new bytes[](1);
        inputs[0] = abi.encode(actions, params);
        vm.prank(alice);
        UR.execute(abi.encodePacked(V4_SWAP), inputs, block.timestamp);
        return IERC20(V4Currency.unwrap(cOut)).balanceOf(alice) - before;
    }
}
