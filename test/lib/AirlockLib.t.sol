// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {LiquidityAmounts} from "v4-core/test/utils/LiquidityAmounts.sol";
import {AirlockLibHarness} from "test/utils/AirlockLibHarness.sol";

/// @notice The capacity arithmetic of `AirlockLib`, fork free: the pool is a reserve pair at a free price and
/// size, and the parked books and the residual are free inputs, so the states cover more than a fork reaches.
/// @dev `_removalExecutes` is a port of the arithmetic of `AirlockLib._removeDepth` (the parked leg, the ledger
/// pull, the one floored fiat burn). The pull takes exactly the redemption tokens asked and floors the fiat it
/// takes with them. It is checked against the real removal only through the fork tests in `Realization.t.sol`,
/// so a change to `_removeDepth` or to the hook's `withdrawSlice` has to be mirrored here. The `Pool` fields
/// (`sqrtP`, `liq`) only generate a reserve pair of a realistic size and ratio; the pool itself is that pair.
contract AirlockLibCapacityTest is Test {
    uint256 internal constant USDC_TO_WAD = 1e12;
    uint256 internal constant HOLDBACK = 2; // `CAPACITY_BUDGET_HOLDBACK`

    /// @dev Where the pool ratio sits within this many fiat wei of the protocol rate, the pull's own fiat
    /// nearly pays for the exercise and the margin is a few wei.
    uint256 internal constant EDGE_SURPLUS = 1e6;

    /// @dev The largest token amount a v4 position can move in or out, `type(int128).max` (about 1.7e38).
    uint256 internal constant MAX_POOL_AMOUNT = uint256(uint128(type(int128).max));

    AirlockLibHarness internal harness;

    struct Pool {
        bool ftIsC0;
        uint160 sqrtP;
        uint128 liq;
    }

    struct Books {
        uint256 rate; // protocol rate, WAD
        uint256 zR;
        uint256 zF;
        uint256 sRes;
    }

    function setUp() public {
        harness = new AirlockLibHarness();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Model helpers                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _bounds() internal pure returns (uint160 lo, uint160 hi) {
        lo = TickMath.getSqrtPriceAtTick(TickMath.minUsableTick(60));
        hi = TickMath.getSqrtPriceAtTick(TickMath.maxUsableTick(60));
    }

    /// @dev The reserve pair the generator's price and liquidity stand for, redemption tokens then fiat.
    function _reserves(Pool memory p) internal pure returns (uint256 xR, uint256 yF) {
        (uint160 lo, uint160 hi) = _bounds();
        (uint256 a0, uint256 a1) = LiquidityAmounts.getAmountsForLiquidity(p.sqrtP, lo, hi, p.liq);
        (xR, yF) = p.ftIsC0 ? (a1, a0) : (a0, a1);
    }

    /// @dev A reserve pair whose spot price is `1e15 * 10^k` fiat per redemption token (k from the seed).
    function _pool(bool ftIsC0, uint256 priceSeed, uint256 liqSeed, uint256 minLiqExp)
        internal
        pure
        returns (Pool memory p)
    {
        uint256 e = bound(priceSeed, 0, 80);
        uint256 rho = (1e15 * 10 ** (e / 8)) * (100 + (e % 8) * 120) / 100;
        uint256 price = ftIsC0 ? (1e36 / rho) : rho; // token1 per token0, WAD
        uint256 sq = Math.sqrt(Math.mulDiv(price, uint256(1) << 192, 1e18));
        (uint160 lo, uint160 hi) = _bounds();
        if (sq <= lo) sq = uint256(lo) + 1;
        if (sq >= hi) sq = uint256(hi) - 1;
        p.ftIsC0 = ftIsC0;
        p.sqrtP = uint160(sq);
        uint256 le = bound(liqSeed, minLiqExp, 30);
        p.liq = uint128(10 ** le + (liqSeed % 10 ** le));
        // A position's token amounts move through the pool as int128, so neither leg can exceed that. At
        // low prices a large liquidity would put a leg past it; scale the liquidity down instead.
        (uint256 x, uint256 y) = _reserves(p);
        uint256 biggest = Math.max(x, y);
        if (biggest > MAX_POOL_AMOUNT) {
            p.liq = uint128(Math.max(1, Math.mulDiv(p.liq, MAX_POOL_AMOUNT, biggest)));
        }
    }

    /// @dev Whether a removal of `rOut` redemption tokens passes the parked-fiat check.
    function _removalExecutes(Pool memory p, Books memory b, uint256 rOut) internal pure returns (bool) {
        uint256 fromParked = Math.min(rOut, Math.min(b.zR, Math.mulDiv(b.zF, 1e18, b.rate)));
        uint256 exercised = fromParked;
        uint256 zF = b.zF;
        uint256 fromPool = rOut - fromParked;
        if (fromPool > 0) {
            (uint256 xR, uint256 yF) = _reserves(p);
            if (fromPool > Math.min(b.sRes, xR)) return false;
            // The ledger pull: the redemption leg is exact and the fiat leg floors.
            zF += Math.mulDiv(yF, fromPool, xR);
            exercised = fromParked + fromPool;
        }
        return Math.mulDiv(exercised, b.rate, 1e18) <= zF;
    }

    function _capacity(Pool memory p, Books memory b) internal view returns (uint256) {
        (uint256 xR, uint256 yF) = _reserves(p);
        return harness.capacityOf(b.zR, b.zF, b.rate, Math.min(b.sRes, xR), xR, yF);
    }

    /// @dev The capacity as shipped before the `pullFiat <= yF` branch held anything back.
    function _capacityWithoutSurplusRule(Pool memory p, Books memory b) internal pure returns (uint256) {
        (uint256 xR, uint256 yF) = _reserves(p);
        uint256 sRes = Math.min(b.sRes, xR);
        uint256 zStar = Math.min(b.zR, Math.mulDiv(b.zF, 1e18, b.rate));
        uint256 pullFiat = Math.mulDiv(b.rate, xR, 1e18, Math.Rounding.Ceil);
        uint256 rStar;
        if (pullFiat > yF) {
            uint256 budget = b.zF - Math.mulDiv(zStar, b.rate, 1e18);
            budget = budget > HOLDBACK ? budget - HOLDBACK : 0;
            rStar = Math.min(sRes, Math.mulDiv(budget, xR, pullFiat - yF));
        } else {
            rStar = sRes;
        }
        return (zStar + rStar) / USDC_TO_WAD;
    }

    /// @dev The capacity with no edge rule: the budget arm while the pull's fiat, plus the fiat one
    /// redemption-token wei costs, is over the position's fiat, and the whole residual otherwise.
    function _capacityWithoutEdgeRule(Pool memory p, Books memory b) internal pure returns (uint256) {
        (uint256 xR, uint256 yF) = _reserves(p);
        uint256 sRes = Math.min(b.sRes, xR);
        uint256 zStar = Math.min(b.zR, Math.mulDiv(b.zF, 1e18, b.rate));
        uint256 pullFiat = Math.mulDiv(b.rate, xR, 1e18, Math.Rounding.Ceil);
        uint256 q = Math.ceilDiv(b.rate, 1e18);
        uint256 rStar;
        if (pullFiat + q > yF) {
            uint256 budget = b.zF - Math.mulDiv(zStar, b.rate, 1e18);
            budget = budget > HOLDBACK ? budget - HOLDBACK : 0;
            rStar = Math.min(sRes, Math.mulDiv(budget, xR, pullFiat + q - yF));
        } else {
            rStar = sRes;
        }
        uint256 units = (b.zR + xR) / USDC_TO_WAD; // one whole unit of the supply always stays
        return Math.min((zStar + rStar) / USDC_TO_WAD, units == 0 ? 0 : units - 1);
    }

    /// @dev A state on the `pullFiat <= yF` side: the protocol rate at, or a few wei under, the position's
    /// own fiat per redemption token; parked fiat the binding side with at most `maxBudget` spare wei; and a
    /// residual that lands the capacity exactly on a 6 dp multiple, so the 6 dp floor hides no shortfall.
    function _edgeState(
        bool ftIsC0,
        uint256 priceSeed,
        uint256 liqSeed,
        uint256 under,
        uint256 zfSeed,
        uint256 kSeed,
        uint256 maxBudget,
        uint256 minLiqExp
    ) internal pure returns (bool ok, Pool memory p, Books memory b, uint256 k) {
        p = _pool(ftIsC0, priceSeed, liqSeed, minLiqExp);
        (uint256 xR, uint256 yF) = _reserves(p);
        if (xR < 5e12 || yF == 0) return (false, p, b, 0);
        uint256 rEdge = Math.mulDiv(yF, 1e18, xR);
        under = under % 4;
        if (rEdge <= under + 1e6) return (false, p, b, 0);
        b.rate = rEdge - under;
        if (Math.mulDiv(b.rate, xR, 1e18, Math.Rounding.Ceil) > yF) return (false, p, b, 0);
        b.zR = 100 * (xR + 1e18); // far above what parked fiat exercises, so the parked fiat binds
        uint256 zf = bound(zfSeed, 1e6, Math.mulDiv(xR, b.rate, 1e18) + 1e6);
        bool found;
        for (uint256 j = 0; j < 4000; j++) {
            uint256 zStar = Math.mulDiv(zf + j, 1e18, b.rate);
            if (zf + j - Math.mulDiv(zStar, b.rate, 1e18) <= maxBudget) {
                zf += j;
                found = true;
                break;
            }
        }
        if (!found) return (false, p, b, 0);
        b.zF = zf;
        uint256 zStarFinal = Math.mulDiv(b.zF, 1e18, b.rate);
        uint256 kMin = zStarFinal / USDC_TO_WAD + 1;
        uint256 kMax = (zStarFinal + xR) / USDC_TO_WAD;
        if (kMax <= kMin) return (false, p, b, 0);
        k = kMin + (kSeed % (kMax - kMin));
        b.sRes = k * USDC_TO_WAD - zStarFinal;
        if (b.sRes > xR || b.sRes == 0) return (false, p, b, 0);
        return (true, p, b, k);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Regression                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A state the fuzz below found on the unfixed formula: the protocol rate at or just under the
    /// position's own fiat per redemption token, so the pull's fiat nearly pays for its own exercise, and
    /// parked fiat that binds with one spare wei. The unfixed capacity took the whole residual, and a
    /// removal of it was a fiat wei short.
    function _edgeStateFixed(bool ftIsC0) internal view returns (Pool memory p, Books memory b, uint256 k) {
        p.ftIsC0 = ftIsC0;
        p.sqrtP = ftIsC0 ? 25_054_144_837_504_793_118_641_380_156 : 250_541_448_375_047_931_186_413_801_569;
        p.liq = 107_643_001_449_315_492;
        b.rate = 10_000_000_000_000_000_261;
        b.zR = 103_403_970_587_566_428_500;
        b.zF = 337_014_717_326_769_079;
        b.sRes = 31_711_528_267_323_093;
        k = 65_413;
        (uint256 xR, uint256 yF) = _reserves(p);
        assertLe(Math.mulDiv(b.rate, xR, 1e18, Math.Rounding.Ceil), yF, "state is on the surplus side");
    }

    function _assertFixedStateExecutes(bool ftIsC0) internal view {
        (Pool memory p, Books memory b,) = _edgeStateFixed(ftIsC0);
        uint256 cap = _capacity(p, b);
        assertTrue(_removalExecutes(p, b, cap * USDC_TO_WAD), "a removal of the capacity executes");
    }

    function _assertFixedStateNeedsNoMargin(bool ftIsC0) internal view {
        (Pool memory p, Books memory b, uint256 k) = _edgeStateFixed(ftIsC0);
        uint256 oldCap = _capacityWithoutSurplusRule(p, b);
        assertEq(oldCap, k, "the capacity without the surplus rule takes the whole residual");
        assertTrue(_removalExecutes(p, b, oldCap * USDC_TO_WAD), "and a removal of it still executes");
    }

    function test_capacityOf_removalOfTheCapacityExecutes_poolRatioNearRate_ftIsCurrency0() public view {
        _assertFixedStateExecutes(true);
    }

    function test_capacityOf_removalOfTheCapacityExecutes_poolRatioNearRate_ftIsCurrency1() public view {
        _assertFixedStateExecutes(false);
    }

    /// @dev At the same states the capacity without the surplus rule also executes: the ledger pull takes the
    /// redemption tokens exactly, so the margin the surplus rule keeps is slack and not a requirement.
    function test_capacityOf_removalWithoutTheSurplusRuleExecutes_poolRatioNearRate_ftIsCurrency0() public view {
        _assertFixedStateNeedsNoMargin(true);
    }

    function test_capacityOf_removalWithoutTheSurplusRuleExecutes_poolRatioNearRate_ftIsCurrency1() public view {
        _assertFixedStateNeedsNoMargin(false);
    }

    /// @dev A state with one fiat wei of pull surplus, one spare parked wei, and a residual that is 97% of
    /// the pool's redemption tokens. Only that share of the pool leg is pulled, so only that share of the
    /// surplus pays for the exercise.
    function _partialResidualState() internal view returns (Pool memory p, Books memory b, uint256 k) {
        p.ftIsC0 = false;
        p.sqrtP = 1_175_143_557_947_312_992_052_796_392_174;
        p.liq = 15_784_771_366_796_601_969;
        b.rate = 220_000_000_000_000_000_378;
        b.zR = 206_420_906_845_079_908_300;
        b.zF = 198_754_638_728_333_901_082;
        b.sRes = 1_034_246_823_962_118_633;
        k = 1_937_677;
        (uint256 xR, uint256 yF) = _reserves(p);
        assertEq(yF - Math.mulDiv(b.rate, xR, 1e18, Math.Rounding.Ceil), 1, "one wei of pull surplus");
        assertLt(b.sRes, xR, "the residual is part of the position");
    }

    function test_capacityOf_removalOfTheCapacityExecutes_residualBelowThePosition_ftIsCurrency1() public view {
        (Pool memory p, Books memory b,) = _partialResidualState();
        uint256 cap = _capacity(p, b);
        assertTrue(_removalExecutes(p, b, cap * USDC_TO_WAD), "a removal of the capacity executes");
    }

    /// @dev The capacity that counts the whole surplus, whatever share is pulled, also executes here: the ledger
    /// pull takes the share of the fiat that the share of the redemption tokens asks, with no position rounding.
    function test_capacityOf_removalOfTheWholeSurplusCapacityExecutes_residualBelowThePosition() public view {
        (Pool memory p, Books memory b, uint256 k) = _partialResidualState();
        uint256 oldCap = _capacityWithoutSurplusRule(p, b);
        assertEq(oldCap, k, "the capacity without the surplus rule takes the whole residual");
        assertTrue(_removalExecutes(p, b, oldCap * USDC_TO_WAD), "and a removal of it still executes");
        (uint256 xR, uint256 yF) = _reserves(p);
        uint256 pullFiat = Math.mulDiv(b.rate, xR, 1e18, Math.Rounding.Ceil);
        uint256 zStar = Math.mulDiv(b.zF, 1e18, b.rate);
        uint256 budget = b.zF - Math.mulDiv(zStar, b.rate, 1e18);
        assertGe((yF - pullFiat) + budget, HOLDBACK, "the whole-surplus test accepts this state");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Fuzz                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _assertEdgeRemovalExecutes(
        bool ftIsC0,
        uint256 priceSeed,
        uint256 liqSeed,
        uint256 under,
        uint256 zfSeed,
        uint256 kSeed,
        uint256 below
    ) internal view {
        (bool ok, Pool memory p, Books memory b,) = _edgeState(ftIsC0, priceSeed, liqSeed, under, zfSeed, kSeed, 5, 6);
        // About half of the draws do not build a valid edge state. Returning rather than assuming keeps the
        // run count clear of the rejection cap (65,536) that the 100,000 runs of the nightly profile would pass.
        if (!ok) return;
        uint256 cap = _capacity(p, b);
        assertTrue(_removalExecutes(p, b, cap * USDC_TO_WAD), "a removal of the capacity executes");
        if (cap > 0) {
            assertTrue(
                _removalExecutes(p, b, cap * USDC_TO_WAD - bound(below, 0, 5)),
                "a removal a few wei under the capacity executes"
            );
        }
    }

    function test_fuzz_capacityOf_edgeRemovalExecutes_ftIsCurrency0(
        uint256 priceSeed,
        uint256 liqSeed,
        uint256 under,
        uint256 zfSeed,
        uint256 kSeed,
        uint256 below
    ) public view {
        _assertEdgeRemovalExecutes(true, priceSeed, liqSeed, under, zfSeed, kSeed, below);
    }

    function test_fuzz_capacityOf_edgeRemovalExecutes_ftIsCurrency1(
        uint256 priceSeed,
        uint256 liqSeed,
        uint256 under,
        uint256 zfSeed,
        uint256 kSeed,
        uint256 below
    ) public view {
        _assertEdgeRemovalExecutes(false, priceSeed, liqSeed, under, zfSeed, kSeed, below);
    }

    /// @dev Away from the edge the capacity has no edge rule in it: on the budget side always, and on the
    /// surplus side whenever the share of the surplus that the residual draws, less the fiat one
    /// redemption-token wei costs, is at least `EDGE_SURPLUS` fiat wei.
    function test_fuzz_capacityOf_awayFromTheEdgeEqualsTheShippedFormula(
        bool ftIsC0,
        uint256 priceSeed,
        uint256 liqSeed,
        uint256 rateSeed,
        uint256 zRSeed,
        uint256 zFSeed,
        uint256 sResSeed
    ) public view {
        Pool memory p = _pool(ftIsC0, priceSeed, liqSeed, 3);
        (uint256 xR, uint256 yF) = _reserves(p);
        vm.assume(xR > 0 && yF > 0);
        Books memory b;
        // A rate from a tenth to ten times the position's own fiat per redemption token.
        b.rate = Math.mulDiv(Math.mulDiv(yF, 1e18, xR), bound(rateSeed, 1e17, 1e19), 1e18);
        vm.assume(b.rate > 0);
        b.zR = bound(zRSeed, 0, 2 * xR + 1e18);
        b.zF = bound(zFSeed, 0, 2 * yF + 1e18);
        b.sRes = bound(sResSeed, 0, xR);
        uint256 pullFiat = Math.mulDiv(b.rate, xR, 1e18, Math.Rounding.Ceil);
        uint256 q = Math.ceilDiv(b.rate, 1e18);
        vm.assume(pullFiat + q > yF || Math.mulDiv(yF - pullFiat - q, b.sRes, xR) >= EDGE_SURPLUS);
        assertEq(_capacity(p, b), _capacityWithoutEdgeRule(p, b));
    }
}
