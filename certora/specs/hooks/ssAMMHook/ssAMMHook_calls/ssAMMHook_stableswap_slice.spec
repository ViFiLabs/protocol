// StableSwap maths at tiny reserves: monotone, bounded, solvable, exact at equal reserves. Own file: the curve alone, for its run files.

import "../../../shared/env.spec";
import "../../../shared/constants.spec";
import "../../../shared/math.spec";
import "../setup/ssAMMHook_stableswap_slice_definitions.spec";

// --- high_level ---

// SS-HL-18: for tiny reserves, the stable pool's invariant never falls when the first reserve grows.
// NOTE: Shown for reserves of at most five units, a bounded box of reserves.
rule hlSsInvariantNeverFallsWhenTheFirstReserveGrows(uint256 x1, uint256 x2, uint256 y, uint256 a) {
    requireStableswapSliceD(x1, y, a);
    requireStableswapSliceD(x2, y, a);

    uint256 lower = _ssAMMMath.d(x1, y, a);
    uint256 upper = _ssAMMMath.d(x2, y, a);

    assert(x1 <= x2 => lower <= upper, "adding to the first reserve never shrinks the curve");
}

// SS-HL-19: for tiny reserves, the stable pool's invariant never falls when the second reserve grows.
// NOTE: Shown for reserves of at most five units, a bounded box of reserves.
rule hlSsInvariantNeverFallsWhenTheSecondReserveGrows(uint256 x, uint256 y1, uint256 y2, uint256 a) {
    requireStableswapSliceD(x, y1, a);
    requireStableswapSliceD(x, y2, a);

    uint256 lower = _ssAMMMath.d(x, y1, a);
    uint256 upper = _ssAMMMath.d(x, y2, a);

    assert(y1 <= y2 => lower <= upper, "adding to the second reserve never shrinks the curve");
}

// SS-HL-20: for a tiny invariant, the reserve solved for it never grows as the known reserve grows.
// NOTE: Shown for an invariant of at most 10 units, the known reserve free. Newton step and tails proved over free
// values; by script: loop read from source, all calls below the tails run.
rule hlSsSolvedReserveNeverGrowsWithTheKnownReserve(uint256 x1, uint256 x2, uint256 dInvariant, uint256 a) {
    requireStableswapSliceY(x1, dInvariant, a);
    requireStableswapSliceY(x2, dInvariant, a);

    uint256 larger = _ssAMMMath.y(x1, dInvariant, a);
    uint256 smaller = _ssAMMMath.y(x2, dInvariant, a);

    assert(x1 <= x2 => larger >= smaller, "more of the known reserve leaves less of the other to hold the curve");
}

// SS-HL-21: for a tiny invariant, the reserve solved for it never falls as the invariant grows.
// NOTE: Shown for an invariant of at most 10 units, the known reserve free. Newton step and tails proved over free
// values; by script: loop read from source, all calls below the tails run.
rule hlSsSolvedReserveNeverFallsWithTheInvariant(uint256 x, uint256 d1, uint256 d2, uint256 a) {
    requireStableswapSliceY(x, d1, a);
    requireStableswapSliceY(x, d2, a);

    uint256 smaller = _ssAMMMath.y(x, d1, a);
    uint256 larger = _ssAMMMath.y(x, d2, a);

    assert(d1 <= d2 => smaller <= larger, "a larger invariant asks more of the other reserve");
}

// SS-HL-22: for tiny reserves, the stable pool's invariant never exceeds the sum of its reserves.
// NOTE: Shown for reserves of at most five units, a bounded box of reserves.
rule hlSsInvariantNeverExceedsTheSumOfItsReserves(uint256 x, uint256 y, uint256 a) {
    requireStableswapSliceD(x, y, a);

    uint256 curve = _ssAMMMath.d(x, y, a);

    assert(curve <= x + y, "the curve never values a pool above its two reserves together");
}

// SS-HL-23: for tiny reserves, swapping them moves the StableSwap invariant by at most two units.
// NOTE: Shown for reserves of at most five units, a bounded box of reserves.
rule hlSsInvariantIsSymmetricWithinTwoWei(uint256 x, uint256 y, uint256 a) {
    requireStableswapSliceD(x, y, a);

    uint256 inOrder = _ssAMMMath.d(x, y, a);
    uint256 swapped = _ssAMMMath.d(y, x, a);

    assert(inOrder <= swapped + SS_SYMMETRY_SLACK(),
        "the order the reserves are read in moves the curve by a wei or two");
}

// --- reachability ---

// SS-RC-12: for tiny reserves, the invariant can be computed for two nonzero reserves.
// NOTE: Shown for reserves of at most five units, a bounded box of reserves.
rule rcSsTheSliceCanSolveAnInvariantOnTheBox(uint256 x, uint256 y, uint256 a) {
    requireStableswapSliceD(x, y, a);

    uint256 curve = _ssAMMMath.d(x, y, a);

    satisfy(curve > 0, "the slice's invariant solve can settle on a funded pool");
}

// SS-RC-13: for a tiny nonzero invariant, the other reserve can be solved for it.
// NOTE: Shown for an invariant of at most 10 units, the known reserve free.
rule rcSsTheSliceCanSolveAReserveOnTheBox(uint256 x, uint256 dInvariant, uint256 a) {
    requireStableswapSliceY(x, dInvariant, a);

    uint256 other = _ssAMMMath.y(x, dInvariant, a);

    satisfy(other > 0, "the slice's reserve solve can settle on a funded pool");
}

// --- high_level, continued ---

// SS-HL-46: for tiny reserves, the StableSwap invariant of two equal reserves is exactly their sum.
// NOTE: Shown for reserves of at most five units, a bounded box of reserves.
rule hlSsInvariantOfEqualReservesIsTheirSum(uint256 x, uint256 a) {
    requireStableswapSliceD(x, x, a);

    uint256 curve = _ssAMMMath.d(x, x, a);

    assert(curve == x + x, "a pool holding the same amount on both legs is worth exactly their sum");
}
