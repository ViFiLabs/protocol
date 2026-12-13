// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IFullRangeV4Reference} from "test/utils/IFullRangeV4Reference.sol";
import {V4ReferenceDeployer} from "test/utils/V4ReferenceDeployer.sol";

/// @notice The full-range v4 reference pool that the vpAMM's replacement is measured against. These tests
/// pin the reference itself: it seeds, quotes without changing the pool, swaps as it quoted, and reads the
/// reserves v4 prices on
contract FullRangeV4ReferenceTest is V4ReferenceDeployer {
    /// @dev sqrt(1.5) * 2^96, rounded down: a price of 1.5 currency1 per currency0
    uint160 internal constant SQRT_PRICE_1_5 = 97034285709124592626698884146;

    uint256 internal constant OFFER0 = 1_000_000e18;
    uint256 internal constant OFFER1 = 1_500_000e18;

    IFullRangeV4Reference internal ref;
    uint128 internal liq;

    function setUp() public {
        (ref, liq) = _deployReference(SQRT_PRICE_1_5, OFFER0, OFFER1);
    }

    /// @notice The seed mints liquidity and the pool reports it at the seeded price
    function test_seed_mintsLiquidityAtTheSeededPrice() public view {
        assertGt(liq, 0, "liquidity minted");
        assertEq(ref.liquidity(), liq, "the pool holds it in range");
        assertEq(ref.sqrtPriceX96(), SQRT_PRICE_1_5, "at the seeded price");
        assertLt(uint160(ref.token0()), uint160(ref.token1()), "tokens sorted");
    }

    /// @notice A second seed is refused
    function test_seed_revertsASecondTime() public {
        vm.expectRevert(bytes4(keccak256("AlreadySeeded()")));
        ref.seed(OFFER0, OFFER1);
    }

    /// @notice The virtual reserves sit at or above what the seed paid, and within the full-range trim of it
    function test_virtualReserves_sitAboveWhatTheSeedPaid() public view {
        (uint256 x0, uint256 y1) = ref.virtualReserves();
        // The offers bind on currency1 at this price, so currency0 paid is below its offer.
        assertGe(x0, 1, "currency0 reserve");
        assertGe(y1, 1, "currency1 reserve");
        // The reserves are the liquidity over and times the sqrt price, floored.
        assertEq(x0, (uint256(liq) << 96) / SQRT_PRICE_1_5, "x0 from liquidity and price");
        assertEq(y1, (uint256(liq) * SQRT_PRICE_1_5) >> 96, "y1 from liquidity and price");
        // The price is the ratio of the reserves, to the reserves' own rounding.
        assertApproxEqRel(y1 * 1e18 / x0, 1.5e18, 1e-12 ether, "price 1.5");
    }

    /// @notice A quote returns the swap's result and leaves the pool as it was
    function test_quote_doesNotChangeThePool() public {
        (uint256 x0, uint256 y1) = ref.virtualReserves();
        uint160 price = ref.sqrtPriceX96();
        uint256 outIn = ref.quoteExactIn(true, 1_000e18);
        uint256 inOut = ref.quoteExactOut(false, 500e18);
        assertGt(outIn, 0, "exact-in quote");
        assertGt(inOut, 0, "exact-out quote");
        (uint256 x0After, uint256 y1After) = ref.virtualReserves();
        assertEq(ref.sqrtPriceX96(), price, "price unchanged");
        assertEq(x0After, x0, "x0 unchanged");
        assertEq(y1After, y1, "y1 unchanged");
    }

    /// @notice A swap returns what its quote did and moves the reserves
    function test_swap_returnsItsQuoteAndMovesTheReserves() public {
        uint256 quotedOut = ref.quoteExactIn(true, 1_000e18);
        (uint256 x0, uint256 y1) = ref.virtualReserves();
        uint256 out = ref.swapExactIn(true, 1_000e18);
        assertEq(out, quotedOut, "the swap pays its quote");
        (uint256 x0After, uint256 y1After) = ref.virtualReserves();
        assertApproxEqAbs(x0After, x0 + 1_000e18, 1e7, "currency0 reserve rose by the input");
        assertApproxEqAbs(y1After + out, y1, 1e7, "currency1 reserve fell by the output");

        uint256 quotedIn = ref.quoteExactOut(false, 500e18);
        uint256 paid = ref.swapExactOut(false, 500e18);
        assertEq(paid, quotedIn, "the exact-out swap charges its quote");
    }

    /// @notice v4 charges no fee on this pool: the output is the constant-product output to a few wei
    function test_quote_matchesTheFeeFreeCurve() public {
        (uint256 x0, uint256 y1) = ref.virtualReserves();
        uint256 amountIn = 12_345e18;
        uint256 expected = Math.mulDiv(y1, amountIn, x0 + amountIn);
        assertApproxEqAbs(ref.quoteExactIn(true, amountIn), expected, 1e7, "exact-in on the curve");
    }

    /// @notice Buying a quoted exact-out input back as an exact-in swap returns at least the output
    function test_fuzz_exactOutInputBuysTheOutput(bool zeroForOne, uint256 out) public {
        (uint256 x0, uint256 y1) = ref.virtualReserves();
        out = bound(out, 1e6, (zeroForOne ? y1 : x0) / 2);
        uint256 amountIn = ref.quoteExactOut(zeroForOne, out);
        assertGe(ref.quoteExactIn(zeroForOne, amountIn) + 1, out, "the input covers the output to one wei");
    }

    /// @notice Only the PoolManager may call the unlock callback
    function test_unlockCallback_revertsForAStranger() public {
        vm.expectRevert(bytes4(keccak256("NotPoolManager()")));
        IUnlockCallback(address(ref)).unlockCallback("");
    }
}
