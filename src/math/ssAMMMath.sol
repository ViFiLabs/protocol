// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice The two-coin stableswap invariant, solved by Newton's method as Curve's StableSwap does, for
/// the ssAMM's pair: 4*A*(x + y) + D = 4*A*D + D^3/(4*x*y). WAD in, WAD out
library ssAMMMath {
    uint256 internal constant N = 2;
    uint256 internal constant MAX_ITERATIONS = 255;

    /// @notice Newton's method did not settle to within 1 wei in MAX_ITERATIONS steps
    /// @dev Reverts rather than return an unsettled value
    error DidNotConverge();

    /// @notice The inputs to y are too large to compute with: an intermediate value would overflow
    /// @dev y takes the invariant as a free input, so this is how it refuses a pair that no reserves produce
    error OutOfDomain();

    /// @notice Returns the invariant D for reserves x and y at amplification a
    /// @param x One reserve, WAD
    /// @param _y The other reserve, WAD
    /// @param a The amplification
    /// @return The invariant, WAD
    function d(uint256 x, uint256 _y, uint256 a) internal pure returns (uint256) {
        uint256 s = x + _y;
        if (s == 0) return 0;

        uint256 ann = a * N * N;
        uint256 dInvariant = s;
        for (uint256 i = 0; i < MAX_ITERATIONS; i++) {
            // Built as two divisions so no step cubes D directly and overflows.
            uint256 dP = dInvariant;
            dP = Math.mulDiv(dP, dInvariant, x * N);
            dP = Math.mulDiv(dP, dInvariant, _y * N);

            uint256 dPrev = dInvariant;
            dInvariant = Math.mulDiv(ann * s + dP * N, dInvariant, (ann - 1) * dInvariant + (N + 1) * dP);

            if (_within1(dInvariant, dPrev)) return dInvariant;
        }
        revert DidNotConverge();
    }

    /// @notice The invariant D for reserves x and y at amplification a, read without reverting
    /// @dev The arithmetic of d, checked step by step: wherever d would revert, this returns ok false, and
    /// wherever d returns, this returns the same value. A pool with either reserve at zero has no invariant
    /// to settle on and reads as zero, with ok true. For the core's theta read, which must never block a
    /// swap, a withdrawal, a claim or a termination check
    /// @param x One reserve, WAD
    /// @param _y The other reserve, WAD
    /// @param a The amplification
    /// @return ok False when the invariant could not be settled: an intermediate value overflowed or
    /// Newton's method did not close in MAX_ITERATIONS steps
    /// @return dInvariant The invariant, WAD; zero when a reserve is zero or ok is false
    function tryD(uint256 x, uint256 _y, uint256 a) internal pure returns (bool ok, uint256 dInvariant) {
        if (x == 0 || _y == 0) return (true, 0);

        (bool okS, uint256 s) = Math.tryAdd(x, _y);
        (bool okAnn, uint256 ann) = Math.tryMul(a, N * N);
        (bool okAnnS, uint256 annS) = Math.tryMul(ann, s);
        // ann is zero only for a zero amplification, which d reverts on too.
        if (!okS || !okAnn || !okAnnS || ann == 0) return (false, 0);

        dInvariant = s;
        for (uint256 i = 0; i < MAX_ITERATIONS; i++) {
            uint256 dPrev = dInvariant;
            (ok, dInvariant) = _tryStep(x, _y, ann, annS, dPrev);
            if (!ok) return (false, 0);
            if (_within1(dInvariant, dPrev)) return (true, dInvariant);
        }
        return (false, 0);
    }

    /// @notice The invariant D for reserves x and y at amplification a, read so that it never reverts and never
    /// reads low
    /// @dev Tries x then y, then y then x, and takes the first that settles: the solver's start and its
    /// rounding depend on the order, so a pair that fails one way can settle the other, to within the solver's
    /// rounding of the same D. A pair that settles neither way reads x + y. The invariant never exceeds x + y, so
    /// the sum is an upper bound: it cannot read a live pool low, and a dust pool's sum is dust. A pool with
    /// either reserve at zero reads zero, as in tryD. A sum past 256 bits reads type(uint256).max. For the
    /// core's theta read
    /// @param x One reserve, WAD
    /// @param _y The other reserve, WAD
    /// @param a The amplification
    /// @return The invariant, WAD, or the sum of the reserves when neither order settles
    function readD(uint256 x, uint256 _y, uint256 a) internal pure returns (uint256) {
        (bool ok, uint256 dInvariant) = tryD(x, _y, a);
        if (ok) return dInvariant;
        (ok, dInvariant) = tryD(_y, x, a);
        if (ok) return dInvariant;
        (ok, dInvariant) = Math.tryAdd(x, _y);
        return ok ? dInvariant : type(uint256).max;
    }

    /// @notice Returns the other reserve that keeps the invariant at dInvariant, given reserve x
    /// @param x The known reserve, WAD
    /// @param dInvariant The invariant to hold, WAD
    /// @param a The amplification
    /// @return The other reserve, WAD
    function y(uint256 x, uint256 dInvariant, uint256 a) internal pure returns (uint256) {
        uint256 ann = a * N * N;

        // The coefficients of the quadratic in y that each Newton step solves.
        uint256 c = dInvariant;
        c = _mulDiv(c, dInvariant, x * N);
        c = _mulDiv(c, dInvariant, ann * N);
        uint256 b = x + dInvariant / ann;

        uint256 yy = dInvariant;
        for (uint256 i = 0; i < MAX_ITERATIONS; i++) {
            uint256 yPrev = yy;
            // yy * yy fits in 256 bits exactly when yy fits in 128.
            if (yy > type(uint128).max) revert OutOfDomain();
            yy = (yy * yy + c) / (2 * yy + b - dInvariant);

            if (_within1(yy, yPrev)) return yy;
        }
        revert DidNotConverge();
    }

    /// @dev One Newton step of d, with every product and sum checked. ok is false on an overflow or a
    /// zero divisor, where d's own step would revert
    function _tryStep(uint256 x, uint256 _y, uint256 ann, uint256 annS, uint256 dInvariant)
        private
        pure
        returns (bool ok, uint256 next)
    {
        (bool okX, uint256 x2) = Math.tryMul(x, N);
        (bool okY, uint256 y2) = Math.tryMul(_y, N);
        if (!okX || !okY) return (false, 0);

        uint256 dP;
        (ok, dP) = _tryMulDiv(dInvariant, dInvariant, x2);
        if (!ok) return (false, 0);
        (ok, dP) = _tryMulDiv(dP, dInvariant, y2);
        if (!ok) return (false, 0);

        uint256 numerator;
        uint256 denominator;
        (ok, numerator, denominator) = _tryStepTerms(dP, ann, annS, dInvariant);
        if (!ok) return (false, 0);

        return _tryMulDiv(numerator, dInvariant, denominator);
    }

    /// @dev The numerator annS + dP*N and the denominator (ann - 1)*dInvariant + dP*(N + 1) of one Newton
    /// step, with every product and sum checked. Kept apart from _tryStep so that neither function holds
    /// more values than the stack can reach when the code is compiled without the IR pipeline.
    function _tryStepTerms(uint256 dP, uint256 ann, uint256 annS, uint256 dInvariant)
        private
        pure
        returns (bool ok, uint256 numerator, uint256 denominator)
    {
        (bool ok1, uint256 dP2) = Math.tryMul(dP, N);
        (bool ok2, uint256 sumN) = Math.tryAdd(annS, dP2);
        (bool ok3, uint256 annD) = Math.tryMul(ann - 1, dInvariant);
        (bool ok4, uint256 dP3) = Math.tryMul(dP, N + 1);
        (bool ok5, uint256 sumD) = Math.tryAdd(annD, dP3);
        if (!ok1 || !ok2 || !ok3 || !ok4 || !ok5) return (false, 0, 0);
        return (true, sumN, sumD);
    }

    /// @dev Math.mulDiv, but a zero divisor or a result beyond 256 bits returns ok false instead of reverting
    function _tryMulDiv(uint256 p, uint256 q, uint256 denominator) private pure returns (bool, uint256) {
        (uint256 high,) = Math.mul512(p, q);
        if (denominator == 0 || denominator <= high) return (false, 0);
        return (true, Math.mulDiv(p, q, denominator));
    }

    function _within1(uint256 a, uint256 b) private pure returns (bool) {
        return a > b ? a - b <= 1 : b - a <= 1;
    }

    /// @dev Math.mulDiv, but an overflowing result reverts with OutOfDomain instead of a bare panic
    function _mulDiv(uint256 p, uint256 q, uint256 denominator) private pure returns (uint256) {
        (uint256 high,) = Math.mul512(p, q);
        if (high != 0 && denominator <= high) revert OutOfDomain();
        return Math.mulDiv(p, q, denominator);
    }
}
