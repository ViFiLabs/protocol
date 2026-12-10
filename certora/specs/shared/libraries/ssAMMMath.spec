// ssAMMMath's StableSwap solve: d and y free but deterministic and monotone; magnitudes and symmetry not modelled.
// tryD answers as d where it settles; readD is its own body over tryD, so the core's theta read runs no loop.

methods {
    // UNSAFE: past the refusals below, a fixed d monotone in each reserve; DidNotConverge and other overflows answered
    function ssAMMMath.d(uint256 x, uint256 y, uint256 a) internal returns (uint256) => dSsAMMMathCVL(x, y, a);

    // UNSAFE: past the refusals below, a fixed monotone y; DidNotConverge, later OutOfDomain, overflows answered
    function ssAMMMath.y(uint256 x, uint256 dInvariant, uint256 a) internal returns (uint256)
        => ySsAMMMathCVL(x, dInvariant, a);

    // UNSAFE: past its refusals, tryD settles or not freely per input, and a settled D is d's, at most x + y
    function ssAMMMath.tryD(uint256 x, uint256 y, uint256 a) internal returns (bool, uint256)
        => tryDSsAMMMathCVL(x, y, a);

    // SAFE: readD's own body, its two ordered tries of the summary above and the sum
    function ssAMMMath.readD(uint256 x, uint256 y, uint256 a) internal returns (uint256) => readDSsAMMMathCVL(x, y, a);
}

// Whether tryD's Newton loop settles for reserves x and y at amplification a, past its refusals
persistent ghost ghostSsAMMMathTryDSettles(uint256, uint256, uint256) returns bool;

// The number of coins, N of ssAMMMath.sol, retyped: an internal constant with no getter
definition N_SSAMMMATH() returns mathint = 2;

// Calls the summaries answered, so a sanity rule can show they reached the bytecode
persistent ghost mathint ghostSsAMMMathHits;

// The invariant d returns for reserves x and y at amplification a
persistent ghost ghostSsAMMMathD(uint256, uint256, uint256) returns uint256 {
    // UNSAFE: the invariant never falls when the first reserve grows; not shown for the one wei stop.
    axiom forall uint256 x1. forall uint256 x2. forall uint256 y. forall uint256 a.
        x1 <= x2 => ghostSsAMMMathD(x1, y, a) <= ghostSsAMMMathD(x2, y, a);
    // UNSAFE: the invariant never falls when the second reserve grows; not shown for the one wei stop.
    axiom forall uint256 x. forall uint256 y1. forall uint256 y2. forall uint256 a.
        y1 <= y2 => ghostSsAMMMathD(x, y1, a) <= ghostSsAMMMathD(x, y2, a);
}

// The other reserve y returns for the known reserve x and the invariant dInvariant at amplification a
persistent ghost ghostSsAMMMathY(uint256, uint256, uint256) returns uint256 {
    // UNSAFE: the other reserve never grows when the known reserve grows; not shown for the one wei stop.
    axiom forall uint256 x1. forall uint256 x2. forall uint256 dInvariant. forall uint256 a.
        x1 <= x2 => ghostSsAMMMathY(x1, dInvariant, a) >= ghostSsAMMMathY(x2, dInvariant, a);
    // UNSAFE: the other reserve never falls when the invariant grows; not shown for the one wei stop.
    axiom forall uint256 x. forall uint256 d1. forall uint256 d2. forall uint256 a.
        d1 <= d2 => ghostSsAMMMathY(x, d1, a) <= ghostSsAMMMathY(x, d2, a);
}

function dSsAMMMathCVL(uint256 x, uint256 y, uint256 a) returns uint256 {
    ghostSsAMMMathHits = ghostSsAMMMathHits + 1;
    mathint s = to_mathint(x) + to_mathint(y);
    if (s > max_uint256) {
        revert("the reserve sum overflows");
    }
    if (s == 0) {
        return 0;
    }
    // The first step always runs: it divides by each reserve times N and computes ann * s and ann minus one.
    mathint ann = to_mathint(a) * N_SSAMMMATH() * N_SSAMMMATH();
    if (x == 0 || y == 0) {
        revert("d divides by a zero reserve");
    }
    if (ann > max_uint256 || to_mathint(x) * N_SSAMMMATH() > max_uint256
        || to_mathint(y) * N_SSAMMMATH() > max_uint256) {
        revert("d overflows before its first step");
    }
    if (a == 0) {
        revert("d underflows at a zero amplification");
    }
    if (ann * s > max_uint256) {
        revert("d overflows in its first step");
    }
    return ghostSsAMMMathD(x, y, a);
}

function ySsAMMMathCVL(uint256 x, uint256 dInvariant, uint256 a) returns uint256 {
    ghostSsAMMMathHits = ghostSsAMMMathHits + 1;
    // Before its loop y divides by x * N and ann * N; its first iterate, the invariant, is refused above 128 bits.
    mathint ann = to_mathint(a) * N_SSAMMMATH() * N_SSAMMMATH();
    if (ann * N_SSAMMMATH() > max_uint256 || to_mathint(x) * N_SSAMMMATH() > max_uint256) {
        revert("y overflows before its loop");
    }
    if (x == 0 || a == 0) {
        revert("y divides by zero");
    }
    if (to_mathint(dInvariant) > max_uint128) {
        revert("OutOfDomain");
    }
    if (dInvariant == 0) {
        // c is zero and every step returns zero, so y settles at zero in its first step.
        return 0;
    }
    return ghostSsAMMMathY(x, dInvariant, a);
}

function tryDSsAMMMathCVL(uint256 x, uint256 y, uint256 a) returns (bool, uint256) {
    ghostSsAMMMathHits = ghostSsAMMMathHits + 1;
    if (x == 0 || y == 0) {
        return (true, 0);
    }
    // Before the loop tryD checks the sum, ann and ann * s; every step checks x * N and y * N first.
    mathint s = to_mathint(x) + to_mathint(y);
    mathint ann = to_mathint(a) * N_SSAMMMATH() * N_SSAMMMATH();
    if (s > max_uint256 || ann > max_uint256 || ann * s > max_uint256 || a == 0
        || to_mathint(x) * N_SSAMMMATH() > max_uint256 || to_mathint(y) * N_SSAMMMATH() > max_uint256) {
        return (false, 0);
    }
    if (!ghostSsAMMMathTryDSettles(x, y, a)) {
        return (false, 0);
    }
    uint256 dInvariant = ghostSsAMMMathD(x, y, a);
    require(to_mathint(dInvariant) <= s,
        "UNSAFE: a settled D is at most x + y, where the solve starts; not shown for the floored steps");
    return (true, dInvariant);
}

function readDSsAMMMathCVL(uint256 x, uint256 y, uint256 a) returns uint256 {
    bool okXY;
    uint256 dXY;
    okXY, dXY = tryDSsAMMMathCVL(x, y, a);
    if (okXY) {
        return dXY;
    }
    bool okYX;
    uint256 dYX;
    okYX, dYX = tryDSsAMMMathCVL(y, x, a);
    if (okYX) {
        return dYX;
    }
    mathint s = to_mathint(x) + to_mathint(y);
    return s > max_uint256 ? max_uint256 : require_uint256(s);
}
