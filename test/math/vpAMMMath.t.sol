// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IFullRangeV4Reference} from "test/utils/IFullRangeV4Reference.sol";
import {V4ReferenceDeployer} from "test/utils/V4ReferenceDeployer.sol";
import {vpAMMMath} from "src/math/vpAMMMath.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The vpAMM's constant-product arithmetic, pure and fork free: boundary vectors, bounded fuzz on the
/// rounding rules, the slice and drift properties, and a differential against a hookless full-range v4 pool
contract vpAMMMathTest is V4ReferenceDeployer {
    uint256 internal constant X = 1_000e18;
    uint256 internal constant Y = 1_500e18;
    uint256 internal constant Q96 = 1 << 96;

    /// @dev The largest reserve or amount the product checks use: two of them multiply inside 256 bits with room
    /// for a sum
    uint256 internal constant MAX_PRODUCT_LEG = 1 << 120;

    /// @dev The per-leg ceiling the ledger holds a reserve in
    uint256 internal constant MAX_RESERVE = type(uint128).max;

    /// @dev The measured largest gap between the closed form and v4, as a thousandth of the tolerance, over the
    /// deterministic sweep below
    uint256 internal constant PINNED_MAX_TOLERANCE_USED_MILLI = 458;

    /// @dev The measured largest cumulative ratio drift times the smallest fiat reserve, per operation, in
    /// millionths, over the deterministic sweep below
    uint256 internal constant PINNED_MAX_DRIFT_PER_OP_MICRO = 489_967;

    /// @dev How many times the larger price ratio the differential tolerance allows for flooring: two reserves
    /// floored, and up to three tick-word steps in v4 that each floor their output
    uint256 internal constant WEI_COST_FACTOR = 5;

    /// @dev How far a trade of at most half a reserve moves the price at the far end, as a factor on the price
    /// the pool started at
    uint256 internal constant PRICE_MOVE_FACTOR = 4;

    address internal pm;

    function setUp() public {
        pm = _deployReferenceManager();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Boundary vectors                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_amountOut_zeroAndOneWei() public pure {
        assertEq(vpAMMMath.amountOut(X, Y, 0), 0, "nothing in, nothing out");
        // 1.5e21 / (1e21 + 1) floors to 1
        assertEq(vpAMMMath.amountOut(X, Y, 1), 1, "one wei in");
        // a dust input into a deep pool pays nothing
        assertEq(vpAMMMath.amountOut(1e18, 1, 1), 0, "dust input pays zero");
        assertEq(vpAMMMath.amountOut(X, Y, X), Y / 2, "an input equal to the reserve halves the other leg");
    }

    function test_amountOut_hugeInputStaysBelowTheReserve() public pure {
        uint256 out = vpAMMMath.amountOut(1e18, MAX_RESERVE, MAX_RESERVE);
        assertLt(out, MAX_RESERVE, "an input above int128 still leaves a wei");
        assertEq(out, Math.mulDiv(MAX_RESERVE, MAX_RESERVE, 1e18 + MAX_RESERVE), "the closed form");
    }

    function test_amountOut_revertsOnAnEmptyReserve() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.vpAMM__InsufficientReserves.selector));
        this.callAmountOut(0, Y, 1);
        vm.expectRevert(abi.encodeWithSelector(Errors.vpAMM__InsufficientReserves.selector));
        this.callAmountOut(X, 0, 1);
    }

    function test_amountIn_zeroOneWeiAndTheLastWei() public pure {
        assertEq(vpAMMMath.amountIn(X, Y, 0), 0, "nothing out, nothing in");
        // ceil(1e21 * 1 / (1.5e21 - 1)) = 1
        assertEq(vpAMMMath.amountIn(X, Y, 1), 1, "one wei out");
        // one wei left: the input is the reserve times everything but that wei
        assertEq(vpAMMMath.amountIn(X, Y, Y - 1), X * (Y - 1), "out = R - 1");
    }

    function test_amountIn_revertsAtTheWholeReserveOrAnEmptyOne() public {
        bytes memory err = abi.encodeWithSelector(Errors.vpAMM__InsufficientReserves.selector);
        vm.expectRevert(err);
        this.callAmountIn(X, Y, Y);
        vm.expectRevert(err);
        this.callAmountIn(X, Y, Y + 1);
        vm.expectRevert(err);
        this.callAmountIn(0, Y, 1);
        vm.expectRevert(err);
        this.callAmountIn(X, 0, 0);
    }

    function test_depositSlice_vectors() public pure {
        (uint256 r, uint256 f) = vpAMMMath.depositSlice(X, Y, 10e18, 100e18);
        assertEq(r, 10e18, "redemption offer binds");
        assertEq(f, 15e18, "fiat at the price");

        (r, f) = vpAMMMath.depositSlice(X, Y, 10e18, 12e18);
        assertEq(r, 8e18, "fiat offer binds");
        assertEq(f, 12e18, "all of it");

        (r, f) = vpAMMMath.depositSlice(X, Y, 1, 2);
        assertEq(r, 1, "one wei of redemption");
        assertEq(f, 2, "fiat rounds up from 1.5");

        (r, f) = vpAMMMath.depositSlice(X, Y, 1, 1);
        assertEq(r, 0, "one wei of fiat buys no redemption token");
        assertEq(f, 0, "so the slice is empty");

        (r, f) = vpAMMMath.depositSlice(X, Y, 0, 5);
        assertEq(r, 0, "no redemption offered");
        assertEq(f, 0, "no fiat taken");
    }

    function test_withdrawSlice_vectors() public {
        (uint256 r, uint256 f) = vpAMMMath.withdrawSlice(X, Y, 0);
        assertEq(r + f, 0, "zero takes nothing");

        (r, f) = vpAMMMath.withdrawSlice(X, Y, X);
        assertEq(r, X, "every redemption token");
        assertEq(f, Y, "takes every fiat token");

        (r, f) = vpAMMMath.withdrawSlice(X, Y, X - 1);
        assertEq(r, X - 1, "all but a wei");
        assertEq(f, Y - 2, "the fiat floors, so the pool keeps the residue");

        (r, f) = vpAMMMath.withdrawSlice(0, 0, 0);
        assertEq(r + f, 0, "an emptied pool gives zero for zero");

        vm.expectRevert(abi.encodeWithSelector(Errors.vpAMM__InsufficientReserves.selector));
        this.callWithdrawSlice(X, Y, X + 1);
        vm.expectRevert(abi.encodeWithSelector(Errors.vpAMM__InsufficientReserves.selector));
        this.callWithdrawSlice(0, 0, 1);
    }

    function test_rhoOf_vectors() public {
        assertEq(vpAMMMath.rhoOf(X, Y), 1.5e18, "the exact price");
        assertEq(vpAMMMath.rhoOf(3, 1), 333_333_333_333_333_334, "a third rounds up");
        assertEq(vpAMMMath.rhoOf(1e18, 0), 0, "no fiat is a zero price");
        vm.expectRevert(abi.encodeWithSignature("Panic(uint256)", 0x12));
        this.callRhoOf(0, Y);
    }

    function test_sqrtPriceX96Of_vectors() public {
        assertEq(vpAMMMath.sqrtPriceX96Of(1, 1), Q96, "price 1");
        assertEq(vpAMMMath.sqrtPriceX96Of(1, 4), 2 * Q96, "price 4");
        assertEq(vpAMMMath.sqrtPriceX96Of(4, 1), Q96 / 2, "price 1/4");
        assertEq(vpAMMMath.sqrtPriceX96Of(1, 0), 0, "no fiat is a zero price");
        vm.expectRevert(abi.encodeWithSignature("Panic(uint256)", 0x12));
        this.callSqrtPriceX96Of(0, 1);
        vm.expectRevert(abi.encodeWithSignature("Panic(uint256)", 0x11));
        this.callSqrtPriceX96Of(1, 1 << 64);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Swap rounding fuzz                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice An exact-in swap pays at most the exact curve, never empties a leg, and never lowers k
    function test_fuzz_amountOut_roundsAgainstTheSwapper(uint256 rIn, uint256 rOut, uint256 inAmount) public pure {
        rIn = bound(rIn, 1, MAX_PRODUCT_LEG);
        rOut = bound(rOut, 1, MAX_PRODUCT_LEG);
        inAmount = bound(inAmount, 0, MAX_PRODUCT_LEG);
        uint256 out = vpAMMMath.amountOut(rIn, rOut, inAmount);
        assertLt(out, rOut, "a leg is never emptied");
        assertLe(out * (rIn + inAmount), rOut * inAmount, "at most the exact curve");
        assertGe((rIn + inAmount) * (rOut - out), rIn * rOut, "k never falls");
        // The floor loses less than one wei: one more would exceed the exact curve.
        assertGt((out + 1) * (rIn + inAmount), rOut * inAmount, "the largest whole output");
    }

    /// @notice An exact-out swap charges at least the exact curve and never lowers k
    function test_fuzz_amountIn_roundsAgainstTheSwapper(uint256 rIn, uint256 rOut, uint256 outAmount) public pure {
        rIn = bound(rIn, 1, MAX_PRODUCT_LEG);
        rOut = bound(rOut, 1, MAX_PRODUCT_LEG);
        outAmount = bound(outAmount, 0, rOut - 1);
        uint256 inAmount = vpAMMMath.amountIn(rIn, rOut, outAmount);
        assertGe(inAmount * (rOut - outAmount), rIn * outAmount, "at least the exact curve");
        assertGe((rIn + inAmount) * (rOut - outAmount), rIn * rOut, "k never falls");
        if (inAmount > 0) {
            assertLt((inAmount - 1) * (rOut - outAmount), rIn * outAmount, "the least whole input");
        }
    }

    /// @notice The input an exact-out quote charges buys the output back as an exact-in swap
    function test_fuzz_amountIn_buysTheOutput(uint256 rIn, uint256 rOut, uint256 outAmount) public pure {
        rIn = bound(rIn, 1, MAX_PRODUCT_LEG);
        rOut = bound(rOut, 2, MAX_PRODUCT_LEG);
        outAmount = bound(outAmount, 1, rOut - 1);
        uint256 inAmount = vpAMMMath.amountIn(rIn, rOut, outAmount);
        assertGe(vpAMMMath.amountOut(rIn, rOut, inAmount), outAmount, "exact-in on the charged input");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Slice fuzz                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice A deposit slice stays inside the offer, carries at least the price's fiat, is the largest such
    /// pair, and passes the hook's ratio test in either token order
    function test_fuzz_depositSlice_isTheLargestBalancedPair(uint256 xR, uint256 yF, uint256 rIn, uint256 fIn)
        public
        pure
    {
        xR = bound(xR, 1, MAX_PRODUCT_LEG);
        yF = bound(yF, 1, MAX_PRODUCT_LEG);
        rIn = bound(rIn, 0, MAX_PRODUCT_LEG);
        fIn = bound(fIn, 0, MAX_PRODUCT_LEG);
        (uint256 r, uint256 f) = vpAMMMath.depositSlice(xR, yF, rIn, fIn);
        assertLe(r, rIn, "redemption inside the offer");
        assertLe(f, fIn, "fiat inside the offer");
        assertGe(f * xR, r * yF, "the pair carries at least the price's fiat");
        assertTrue(_ratioOk(r, f, xR, yF), "ratio test with redemption as currency0");
        assertTrue(_ratioOk(f, r, yF, xR), "ratio test with fiat as currency0");
        // Unless the redemption offer binds, one more redemption token would need more fiat than offered.
        if (r < rIn) {
            assertGt(Math.mulDiv(r + 1, yF, xR, Math.Rounding.Ceil), fIn, "no larger pair fits the fiat");
        }
    }

    /// @notice A withdrawal slice takes the exact redemption amount and a floored fiat share
    function test_fuzz_withdrawSlice_floorsTheFiatLeg(uint256 xR, uint256 yF, uint256 rWanted) public pure {
        xR = bound(xR, 1, MAX_PRODUCT_LEG);
        yF = bound(yF, 0, MAX_PRODUCT_LEG);
        rWanted = bound(rWanted, 0, xR);
        (uint256 r, uint256 f) = vpAMMMath.withdrawSlice(xR, yF, rWanted);
        assertEq(r, rWanted, "the redemption tokens asked");
        assertLe(f, yF, "never more fiat than the pool holds");
        assertLe(f * xR, yF * r, "the fiat share rounds down");
        assertLt(yF * r, f * xR + xR, "by less than one wei of fiat");
        assertTrue(_ratioOk(r, f, xR, yF), "ratio test with redemption as currency0");
        assertTrue(_ratioOk(f, r, yF, xR), "ratio test with fiat as currency0");
        if (rWanted == xR) assertEq(f, yF, "taking every redemption token takes every fiat token");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Price and drift fuzz                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice rho rounds up and lies within one wei of the exact ratio
    function test_fuzz_rhoOf_roundsUpByLessThanOneUnitOfX(uint256 xR, uint256 yF) public pure {
        xR = bound(xR, 1, MAX_RESERVE);
        yF = bound(yF, 0, MAX_RESERVE);
        uint256 rho = vpAMMMath.rhoOf(xR, yF);
        assertGe(rho * xR, yF * 1e18, "never below the exact ratio");
        assertLt(rho * xR, yF * 1e18 + xR, "by less than one wei of rho");
    }

    /// @notice The sqrt price is the floor of the root of the ratio's square
    function test_fuzz_sqrtPriceX96Of_isTheFlooredRoot(uint256 reserve0, uint256 reserve1) public pure {
        reserve0 = bound(reserve0, 1, MAX_RESERVE);
        reserve1 = bound(reserve1, 0, Math.min(MAX_RESERVE, reserve0 << 60));
        uint256 s = vpAMMMath.sqrtPriceX96Of(reserve0, reserve1);
        uint256 target = Math.mulDiv(reserve1, 1 << 192, reserve0);
        assertLe(s * s, target, "the root does not exceed the ratio");
        assertGt((s + 1) * (s + 1), target, "and is the largest such");
    }

    /// @notice Operations keep the ratio of the reserves: each deposit or withdrawal moves it by at most one wei
    /// of fiat over the smallest fiat reserve, so a run of N moves it by at most N over that reserve
    function test_fuzz_drift_boundedByOneWeiPerOperation(uint256 xR, uint256 yF, uint256 seed) public pure {
        xR = bound(xR, 1e18, 1e30);
        yF = bound(yF, 1e18, 1e30);
        uint256 steps = 8;
        uint256 micro = _driftMicro(xR, yF, seed, steps);
        assertLe(micro, steps * 1e6, "drift times min fiat reserve is at most one per operation");
    }

    /// @notice Pins the measured largest drift per operation over a fixed sweep of 400 runs
    function test_driftSweep_measuredMaximum() public pure {
        uint256 h = uint256(keccak256("vpAMMMath.drift"));
        uint256 maxMicro;
        for (uint256 i = 0; i < 400; i++) {
            h = uint256(keccak256(abi.encode(h, i)));
            uint256 xR = 1e18 + (h % 1e30);
            uint256 yF = 1e18 + (uint256(keccak256(abi.encode(h, "y"))) % 1e30);
            uint256 steps = 8;
            uint256 perOp = _driftMicro(xR, yF, h, steps) / steps;
            if (perOp > maxMicro) maxMicro = perOp;
        }
        console.log("drift per op, millionths of one wei over min fiat reserve (max):", maxMicro);
        assertLe(maxMicro, PINNED_MAX_DRIFT_PER_OP_MICRO, "within the pinned maximum");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              Differential against v4 full range            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice On v4's floored virtual reserves the closed form tracks v4's own quote to within the sqrt-price
    /// rounding of one step
    /// forge-config: default.fuzz.runs = 300
    /// forge-config: pr.fuzz.runs = 300
    /// forge-config: ci.fuzz.runs = 300
    /// forge-config: nightly.fuzz.runs = 1000
    function test_fuzz_differential_trackV4WithinTolerance(
        uint256 sqrtSeed,
        uint256 liqSeed,
        uint256 amountSeed,
        bool zeroForOne,
        bool exactIn
    ) public {
        (uint256 diff, uint256 tol) = _differentialCase(sqrtSeed, liqSeed, amountSeed, zeroForOne, exactIn);
        assertLe(diff, tol, "within the sqrt-price step and the flooring of the reserves");
    }

    /// @notice Pins the measured gap to v4 over a fixed sweep of 160 cases, as a share of the tolerance
    function test_differentialSweep_measuredMaximum() public {
        uint256 h = uint256(keccak256("vpAMMMath.differential"));
        uint256 maxMilli;
        uint256 maxDiff;
        for (uint256 i = 0; i < 160; i++) {
            h = uint256(keccak256(abi.encode(h, i)));
            (uint256 diff, uint256 tol) = _differentialCase(
                h, uint256(keccak256(abi.encode(h, 1))), uint256(keccak256(abi.encode(h, 2))), i % 2 == 0, i % 4 < 2
            );
            if (diff > maxDiff) maxDiff = diff;
            uint256 milli = Math.mulDiv(diff, 1000, tol);
            if (milli > maxMilli) maxMilli = milli;
        }
        console.log("largest gap to v4, wei:", maxDiff);
        console.log("largest gap as thousandths of the tolerance:", maxMilli);
        assertLe(maxMilli, PINNED_MAX_TOLERANCE_USED_MILLI, "within the pinned share of the tolerance");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Helpers                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The hook's ratio test: |a0 * p1 - a1 * p0| below the larger reference reserve
    function _ratioOk(uint256 a0, uint256 a1, uint256 p0, uint256 p1) internal pure returns (bool) {
        uint256 l = a0 * p1;
        uint256 r = a1 * p0;
        return (l > r ? l - r : r - l) < Math.max(p0, p1);
    }

    /// @dev Runs steps deposits and withdrawals chosen by seed from (xR, yF), and returns the largest drift of the
    /// reserves' ratio from the start, times the smallest fiat reserve met, in millionths
    function _driftMicro(uint256 xR, uint256 yF, uint256 seed, uint256 steps) internal pure returns (uint256 micro) {
        uint256 x0 = xR;
        uint256 y0 = yF;
        uint256 minY = yF;
        for (uint256 i = 0; i < steps; i++) {
            // The step is split out so the coverage build, which compiles without via_ir, stays within the stack.
            (xR, yF) = _driftStep(xR, yF, uint256(keccak256(abi.encode(seed, i))));
            if (yF < minY) minY = yF;
            uint256 l = yF * x0;
            uint256 rr = y0 * xR;
            uint256 d = Math.mulDiv(l > rr ? l - rr : rr - l, minY * 1e6, rr);
            if (d > micro) micro = d;
        }
    }

    /// @dev One deposit or withdrawal chosen by rnd from (xR, yF), and the reserves after it
    function _driftStep(uint256 xR, uint256 yF, uint256 rnd) internal pure returns (uint256, uint256) {
        if (rnd & 1 == 0) {
            (uint256 r, uint256 f) =
                vpAMMMath.depositSlice(xR, yF, (rnd >> 8) % (2 * xR + 1), (rnd >> 136) % (2 * yF + 1));
            return (xR + r, yF + f);
        }
        (uint256 rOut, uint256 fOut) = vpAMMMath.withdrawSlice(xR, yF, (rnd >> 8) % (xR / 2 + 1));
        return (xR - rOut, yF - fOut);
    }

    /// @dev One differential case: a v4 pool at a bounded price and liquidity, a bounded trade, and the gap
    /// between v4's quote and the closed form on v4's own virtual reserves, with its tolerance
    function _differentialCase(uint256 sqrtSeed, uint256 liqSeed, uint256 amountSeed, bool zeroForOne, bool exactIn)
        internal
        returns (uint256 diff, uint256 tol)
    {
        IFullRangeV4Reference ref;
        uint128 liq;
        // Scoped, with the quotes split out, so the coverage build, which compiles without via_ir, stays within
        // the stack.
        {
            uint160 sqrtP = uint160(bound(sqrtSeed, Q96 / 32, 32 * Q96));
            uint256 target = bound(liqSeed, 1e18, 1e30);
            (ref, liq) = _deployReferenceOn(pm, sqrtP, Math.mulDiv(target, Q96, sqrtP), Math.mulDiv(target, sqrtP, Q96));
        }
        (uint256 x0, uint256 y1) = ref.virtualReserves();
        diff = _quoteGap(ref, zeroForOne, exactIn, amountSeed, x0, y1);
        // v4's own step: its sqrt price rounds by one unit, which moves one leg by L / 2^96 and the other by
        // L / (p * 2^96), p = y1 / x0. A trade that halves a reserve moves the price by a factor of four, which
        // quadruples the second figure at the far end. A wei of a reserve is worth up to the larger price ratio
        // in the other token: the closed form floors each reserve, and v4 floors the output of each of the up to
        // three tick-word steps a trade crosses, the cost of which an exact-out quote carries into its input.
        uint256 ratio = Math.max(Math.ceilDiv(x0, y1), Math.ceilDiv(y1, x0));
        tol = 2 + Math.ceilDiv(uint256(liq), Q96) + PRICE_MOVE_FACTOR
            * Math.mulDiv(uint256(liq), x0, y1 * Q96, Math.Rounding.Ceil) + WEI_COST_FACTOR * ratio;
    }

    /// @dev The gap between v4's quote and the closed form for one bounded trade on the virtual reserves x0 and y1
    function _quoteGap(
        IFullRangeV4Reference ref,
        bool zeroForOne,
        bool exactIn,
        uint256 amountSeed,
        uint256 x0,
        uint256 y1
    ) internal returns (uint256) {
        (uint256 rIn, uint256 rOut) = zeroForOne ? (x0, y1) : (y1, x0);
        uint256 v4;
        uint256 closed;
        if (exactIn) {
            uint256 amount = bound(amountSeed, 1, rIn);
            v4 = ref.quoteExactIn(zeroForOne, amount);
            closed = vpAMMMath.amountOut(rIn, rOut, amount);
        } else {
            uint256 amount = bound(amountSeed, 1, rOut / 2);
            v4 = ref.quoteExactOut(zeroForOne, amount);
            closed = vpAMMMath.amountIn(rIn, rOut, amount);
        }
        return v4 > closed ? v4 - closed : closed - v4;
    }

    /// @dev External wrappers, so a revert from an internal call is observed by expectRevert at call depth
    function callAmountOut(uint256 a, uint256 b, uint256 c) external pure returns (uint256) {
        return vpAMMMath.amountOut(a, b, c);
    }

    function callAmountIn(uint256 a, uint256 b, uint256 c) external pure returns (uint256) {
        return vpAMMMath.amountIn(a, b, c);
    }

    function callWithdrawSlice(uint256 a, uint256 b, uint256 c) external pure returns (uint256, uint256) {
        return vpAMMMath.withdrawSlice(a, b, c);
    }

    function callRhoOf(uint256 a, uint256 b) external pure returns (uint256) {
        return vpAMMMath.rhoOf(a, b);
    }

    function callSqrtPriceX96Of(uint256 a, uint256 b) external pure returns (uint160) {
        return vpAMMMath.sqrtPriceX96Of(a, b);
    }
}
