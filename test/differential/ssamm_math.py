#!/usr/bin/env python3
"""Differential reference for src/SsammMath.sol.

Solves the same two-coin stableswap invariant Newton's method solves on-chain, but at
50-digit precision with mpmath instead of WAD fixed-point integers. This is deliberately
the same recurrence, not a different formula -- the point is to catch fixed-point /
rounding drift between the WAD solver and the maths it approximates, not to re-derive the
invariant a second way.

Usage:
    ssamm_math.py d <x_wad> <y_wad> <a>   solves D
    ssamm_math.py y <x_wad> <d_wad> <a>   solves the other reserve

Prints one ABI-encoded uint256 (a 0x-prefixed 32-byte word) on stdout, for vm.ffi to
decode with abi.decode(result, (uint256)).
"""
import sys

import mpmath

mpmath.mp.dps = 50
WAD = mpmath.mpf(10) ** 18
EPSILON = mpmath.mpf(10) ** -30
MAX_ITERATIONS = 1000


def solve_d(x: mpmath.mpf, y: mpmath.mpf, a: mpmath.mpf) -> mpmath.mpf:
    s = x + y
    if s == 0:
        return mpmath.mpf(0)
    ann = a * 4
    dd = s
    for _ in range(MAX_ITERATIONS):
        d_p = dd**3 / (4 * x * y)
        d_prev = dd
        dd = (ann * s + 2 * d_p) * dd / ((ann - 1) * dd + 3 * d_p)
        if abs(dd - d_prev) < EPSILON:
            break
    return dd


def solve_y(x: mpmath.mpf, dd: mpmath.mpf, a: mpmath.mpf) -> mpmath.mpf:
    ann = a * 4
    c = dd**3 / (4 * x * ann)
    b = x + dd / ann
    yy = dd
    for _ in range(MAX_ITERATIONS):
        y_prev = yy
        yy = (yy**2 + c) / (2 * yy + b - dd)
        if abs(yy - y_prev) < EPSILON:
            break
    return yy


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
