#!/usr/bin/env python3
"""Differential reference for src/math/ExitMath.sol.

Solves canon's Definition 7 by root-finding the SPLIT IDENTITY directly rather than
evaluating the closed-form quadratic root. This is deliberate, and the same discipline
`ssamm_math.py` follows: evaluating the same formula at higher precision only catches
fixed-point drift, and agrees with a mis-derived formula exactly as readily as with a
correct one, because both sides would be wrong together.

What both sides claim to satisfy is the identity, not the formula:

    exitF  ==  yF*x/(xR - x)  +  x*pR
               \_swap leg__/     \_exercise_/

so this finds the x that satisfies it, by bisection, and lets the Solidity's closed form
disagree if the algebra from identity to root was wrong.

Usage:  exit_math.py <exitF> <xR> <yF> <pR>      (all WAD integers)
Prints the ABI-encoded uint256 root, floored, for vm.ffi to decode.
"""
import sys
from mpmath import mp, mpf

mp.dps = 50
WAD = mpf(10) ** 18


def residual(x, exit_f, x_r, y_f, p_r):
    """exitF - (swap leg + exercise leg). Zero at the optimal split."""
    return exit_f - (y_f * x / (x_r - x) + x * p_r)


def solve(exit_f, x_r, y_f, p_r):
    if exit_f == 0:
        return mpf(0)
    # The physical root lies strictly inside (0, xR): at x -> xR the swap leg diverges, so
    # the residual falls monotonically from exitF > 0 to -inf. Bisection is enough and, being
    # a different method from the closed form, is what makes this a differential.
    lo, hi = mpf(0), x_r * mpf("0.999999999999")
    for _ in range(400):
        mid = (lo + hi) / 2
        if residual(mid, exit_f, x_r, y_f, p_r) > 0:
            lo = mid
        else:
            hi = mid
    return lo


def main() -> int:
    exit_f, x_r, y_f, p_r = (mpf(a) / WAD for a in sys.argv[1:5])
    x = solve(exit_f, x_r, y_f, p_r)
    print("0x" + format(int(x * WAD), "064x"))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
