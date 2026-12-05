// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {CoreLibHarness} from "test/utils/CoreLibHarness.sol";

/// @notice The vpAMM spot price of `CoreLib.rhoFromSqrtPrice`, fork free and over the whole sqrt price range.
/// @dev `rho` itself is exercised end to end by the fork suites that read it; this file pins the
/// arithmetic. The vectors were computed with Python integers: the exact reciprocal
/// `1e18 * 2^192 / s^2`, rounded up.
contract CoreLibRhoTest is Test {
    uint256 internal constant Q96 = 1 << 96;
    uint256 internal constant WAD = 1e18;
    uint160 internal constant MIN_SQRT_PRICE = TickMath.MIN_SQRT_PRICE;
    uint160 internal constant MAX_SQRT_PRICE = TickMath.MAX_SQRT_PRICE;

    /// @dev The last sqrt price whose price floors to zero in WAD, and the first that does not. Below the
    /// boundary the old floored divisor was zero.
    uint160 internal constant LAST_ZERO_RAW_SQRT = 79228162514632168796;
    uint160 internal constant FIRST_NONZERO_RAW_SQRT = 79228162514632168797;

    CoreLibHarness internal harness;

    function setUp() public {
        harness = new CoreLibHarness();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Reference helpers                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The price in WAD as the old code floored it: amount1 per amount0.
    function _flooredRaw(uint256 s) internal pure returns (uint256) {
        return Math.mulDiv(Math.mulDiv(s, s, Q96), WAD, Q96);
    }

    /// @dev The old FT-first value, `1e36 / raw`. Divides by zero once `raw` is zero.
    function _oldFtFirst(uint256 s) internal pure returns (uint256) {
        return 1e36 / _flooredRaw(s);
    }

    /// @dev The exact `ceil(1e18 * 2^192 / s^2)`, built from floors and remainders: floor(floor(a / s) / s) is
    /// floor(a / s^2), and the quotient is exact when both remainders are zero.
    function _exactCeil(uint256 s) internal pure returns (uint256) {
        uint256 a = WAD * Q96;
        uint256 q1 = Math.mulDiv(a, Q96, s);
        bool inexact = mulmod(a, Q96, s) != 0 || q1 % s != 0;
        return q1 / s + (inexact ? 1 : 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Boundary vectors                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_rhoFromSqrtPrice_ftFirst_unitPriceIsOneWad() public view {
        assertEq(harness.rhoFromSqrtPrice(uint160(Q96), true), 1e18);
    }

    function test_rhoFromSqrtPrice_ftFirst_exactPowersOfTwoHaveNoRoundingResidue() public view {
        assertEq(harness.rhoFromSqrtPrice(uint160(1 << 100), true), 3_906_250_000_000_000, "price 2^8");
        assertEq(harness.rhoFromSqrtPrice(uint160(1 << 92), true), 256e18, "price 2^-8");
    }

    function test_rhoFromSqrtPrice_ftFirst_roundsUpAtAnInexactPrice() public view {
        assertEq(harness.rhoFromSqrtPrice(uint160(1 << 110), true), 3_725_290_299, "floor is 3_725_290_298");
        assertEq(harness.rhoFromSqrtPrice(uint160(1 << 120), true), 3553, "floor is 3552");
    }

    /// @dev A price of 1/1500 fiat tokens per redemption token reciprocates to 1500 WAD and a wei. The old
    /// value, from the floored price, sat 1_500_000 wei above it.
    function test_rhoFromSqrtPrice_ftFirst_atARealisticPriceTheOldValueOvershot() public view {
        uint160 s = 2_045_662_359_789_070_170_858_018_546;
        assertEq(_flooredRaw(s), 666_666_666_666_666, "the old divisor");
        assertEq(_oldFtFirst(s), 1_500_000_000_000_001_500_000, "the old value");
        assertEq(harness.rhoFromSqrtPrice(s, true), 1_500_000_000_000_000_000_001, "the exact value, rounded up");
    }

    /// @dev The sqrt price from which the old divisor was zero. The reciprocal is a real number there, about
    /// 1e36 at the boundary and 3.4e56 at the smallest price a pool can hold.
    function test_rhoFromSqrtPrice_ftFirst_belowTheOldZeroDivisorBoundary() public view {
        assertEq(_flooredRaw(LAST_ZERO_RAW_SQRT), 0, "the old divisor is zero");
        assertEq(_flooredRaw(FIRST_NONZERO_RAW_SQRT), 1, "and one above the boundary it is one");

        assertEq(harness.rhoFromSqrtPrice(LAST_ZERO_RAW_SQRT, true), 999_999_999_990_714_635_029_248_260_340_074_484);
        assertEq(
            harness.rhoFromSqrtPrice(FIRST_NONZERO_RAW_SQRT, true), 999_999_999_990_714_635_004_004_711_373_353_700
        );
    }

    function test_rhoFromSqrtPrice_ftFirst_atTheSmallestPoolPrice() public view {
        assertEq(_flooredRaw(MIN_SQRT_PRICE), 0, "the old divisor is zero at the pool's lowest price");
        assertEq(
            harness.rhoFromSqrtPrice(MIN_SQRT_PRICE, true),
            340_256_786_698_763_678_858_396_856_460_488_307_819_979_090_561_464_864_776
        );
        assertEq(
            harness.rhoFromSqrtPrice(MIN_SQRT_PRICE + 1, true),
            340_256_786_540_325_221_128_184_995_839_410_440_609_792_047_863_013_514_992
        );
    }

    /// @dev At the highest pool price the reciprocal is under one wei and rounds up to one, never to zero and
    /// never a revert.
    function test_rhoFromSqrtPrice_ftFirst_atTheLargestPoolPrice() public view {
        assertEq(harness.rhoFromSqrtPrice(MAX_SQRT_PRICE, true), 1);
        assertEq(harness.rhoFromSqrtPrice(MAX_SQRT_PRICE - 1, true), 1);
    }

    function test_rhoFromSqrtPrice_fiatSecond_isTheFlooredPrice() public view {
        assertEq(harness.rhoFromSqrtPrice(uint160(Q96), false), 1e18);
        assertEq(harness.rhoFromSqrtPrice(uint160(1 << 100), false), 256e18);
        assertEq(harness.rhoFromSqrtPrice(MIN_SQRT_PRICE, false), 0, "a price under one WAD quantum floors to zero");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Bounded fuzz                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Every sqrt price the pool can hold, in the FT-first order: no revert, and the value is exactly the
    /// reciprocal of the price rounded up.
    function test_fuzz_rhoFromSqrtPrice_ftFirst_isTheExactReciprocalRoundedUp(uint160 seed) public view {
        uint256 s = bound(seed, MIN_SQRT_PRICE, MAX_SQRT_PRICE);
        uint256 rho = harness.rhoFromSqrtPrice(uint160(s), true);
        assertEq(rho, _exactCeil(s));
        assertGe(rho, 1, "never zero");
    }

    /// @dev Spread over the exponent, so the fuzzer visits every magnitude of price and not only the large sqrt
    /// prices that a uniform draw lands on.
    function test_fuzz_rhoFromSqrtPrice_ftFirst_acrossEveryMagnitude(uint256 exponentSeed, uint256 mantissaSeed)
        public
        view
    {
        uint256 e = bound(exponentSeed, 33, 159); // 2^33 > MIN_SQRT_PRICE, 2^160 is past the top
        uint256 s = (uint256(1) << e) + bound(mantissaSeed, 0, (uint256(1) << e) - 1);
        s = bound(s, MIN_SQRT_PRICE, MAX_SQRT_PRICE);
        assertEq(harness.rhoFromSqrtPrice(uint160(s), true), _exactCeil(s));
    }

    /// @dev Past the pool's range the result is still defined: any non-zero uint160 divides.
    function test_fuzz_rhoFromSqrtPrice_ftFirst_neverRevertsForANonZeroSqrtPrice(uint160 s) public view {
        s = uint160(bound(s, 1, type(uint160).max));
        assertEq(harness.rhoFromSqrtPrice(s, true), _exactCeil(s));
    }

    /// @dev Against the old value, wherever the old divisor was non-zero. The old value floored the price first,
    /// so it sat above the exact reciprocal by at most `1e36 / raw^2` (about one wei from a price of one WAD
    /// up) and never more than a wei below it.
    function test_fuzz_rhoFromSqrtPrice_ftFirst_staysWithinTheOldFloorsOvershoot(uint256 exponentSeed, uint256 mantissa)
        public
        view
    {
        uint256 e = bound(exponentSeed, 66, 159);
        uint256 s = (uint256(1) << e) + bound(mantissa, 0, (uint256(1) << e) - 1);
        s = bound(s, FIRST_NONZERO_RAW_SQRT, MAX_SQRT_PRICE);
        uint256 raw = _flooredRaw(s);
        uint256 old = _oldFtFirst(s);
        uint256 fresh = harness.rhoFromSqrtPrice(uint160(s), true);

        assertLe(fresh, old + 1, "never above the old value by more than the rounding wei");
        uint256 overshoot = raw >= 1e18 ? 3 : 1e36 / (raw * raw) + 3;
        assertLe(old - Math.min(old, fresh), overshoot, "the old value overshoots by no more than 1e36 / raw^2");
    }

    /// @dev From a price of one WAD up the two values agree to a wei or two.
    function test_fuzz_rhoFromSqrtPrice_ftFirst_agreesWithTheOldValueFromAPriceOfOne(uint256 seed) public view {
        uint256 s = bound(seed, Q96, uint256(MAX_SQRT_PRICE));
        uint256 old = _oldFtFirst(s);
        uint256 fresh = harness.rhoFromSqrtPrice(uint160(s), true);
        assertApproxEqAbs(fresh, old, 1);
    }

    /// @dev The fiat-second order never took a reciprocal, and keeps its value.
    function test_fuzz_rhoFromSqrtPrice_fiatSecond_isUnchanged(uint160 seed) public view {
        uint256 s = bound(seed, MIN_SQRT_PRICE, MAX_SQRT_PRICE);
        assertEq(harness.rhoFromSqrtPrice(uint160(s), false), _flooredRaw(s));
    }
}
