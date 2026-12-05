#!/usr/bin/env python3
"""Differential reference for src/math/ssAMMMath.sol.

Solves the two-coin stableswap invariant directly with a general-purpose root finder
(bisection over the bracket for D, mpmath.findroot for y) at 100-digit precision, rather than replaying the on-chain Newton
recurrence. This is deliberate: replaying the same recurrence at higher precision only
catches fixed-point / rounding drift, and agrees with a mis-derived recurrence just as
readily as with a correct one, since both sides would be wrong together. Solving the
invariant equation itself -- the one thing both sides claim to satisfy, by a different
numerical method -- means a wrong derivation shows up as disagreement.

The invariant, n = 2, Ann = 4A, S = x + y, P = x*y:
    Ann*S + D = Ann*D + D^3 / (4*P)
restated as a residual to root-find, holding whichever of D or the missing reserve is
unknown:
    f(D) = Ann*S + D - Ann*D - D^3/(4*x*y) = 0

Usage:
    ssamm_math.py d <x_wad> <y_wad> <a>   solves D
    ssamm_math.py y <x_wad> <d_wad> <a>   solves the other reserve

Prints one ABI-encoded uint256 (a 0x-prefixed 32-byte word) on stdout, for vm.ffi to
decode with abi.decode(result, (uint256)).
"""
import sys

import mpmath

mpmath.mp.dps = 100
WAD = mpmath.mpf(10) ** 18


def _residual(dd: mpmath.mpf, x: mpmath.mpf, y: mpmath.mpf, ann: mpmath.mpf) -> mpmath.mpf:
    return ann * (x + y) + dd - ann * dd - dd**3 / (4 * x * y)


def solve_d(x: mpmath.mpf, y: mpmath.mpf, a: mpmath.mpf) -> mpmath.mpf:
    if x == 0 or y == 0:
        return mpmath.mpf(0)
    ann = a * 4
    # The residual is positive at D = 0 and not positive at D = x + y, and has one positive root, so
    # bisection over that bracket reaches it at any skew. A root finder started at x + y can leave the
    # bracket where the reserves are far apart, which is where the on-chain solver stops converging.
    lo = mpmath.mpf(0)
    hi = x + y
    for _ in range(600):
        mid = (lo + hi) / 2
        if _residual(mid, x, y, ann) > 0:
            lo = mid
        else:
            hi = mid
    return (lo + hi) / 2


def solve_y(x: mpmath.mpf, dd: mpmath.mpf, a: mpmath.mpf) -> mpmath.mpf:
    ann = a * 4
    return mpmath.findroot(lambda yy: _residual(dd, x, yy, ann), dd)


def main() -> None:
    fn, x_wad, other_wad, a_arg = sys.argv[1:5]

    x = mpmath.mpf(x_wad) / WAD
    other = mpmath.mpf(other_wad) / WAD
    a = mpmath.mpf(int(a_arg))

    if fn == "d":
        result = solve_d(x, other, a)
    elif fn == "y":
        result = solve_y(x, other, a)
    else:
        raise ValueError(f"unknown function {fn!r}")

    result_wad = int(result * WAD)
    sys.stdout.write("0x" + format(result_wad, "064x"))


if __name__ == "__main__":
    main()
