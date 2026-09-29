#!/usr/bin/env python3
"""Differential reference for src/math/VARQMath.sol and VARQ's exact-out legs.

Like exit_math.py, this does not evaluate the closed forms at higher precision. It states what
the code claims to satisfy and solves THAT, by a different method, so a mis-derived quadratic
disagrees instead of agreeing:

  expand  canon P1 (core-maths.md section 5.1) with I2's budget (Definition 6):
              F(u) = u*O_R + Y_F*dR/(X_R + dR),  dR = lambda*u until u*(lambda-1) > C_U, then u + C_U
          F rises strictly in u, so bisection finds the u with F(u) = ftOut.

  exit    canon Definition 7's split identity read with x fixed (Remark 4's USDC-out mode):
              exitF = Y_F*x/(X_R - x) + x*P_R

Usage:  varq_math.py expand <ftOut> <oR> <lambda> <budget> <xR> <yF>   (all WAD integers)
        varq_math.py exit   <x> <xR> <yF> <pR>                          (all WAD integers)
Prints the ABI-encoded uint256 result (expand: u floored; exit: exitF floored) for vm.ffi.
"""
import sys
from mpmath import mp, mpf

mp.dps = 60
WAD = mpf(10) ** 18


def issued_r(u, lam, budget):
    """I2: par plus as much subsidy as the purse holds (the split's two legs, summed)."""
    if lam <= 1 or u * (lam - 1) <= budget:
        return u * lam
    return u + budget


def expansion_out(u, o_r, lam, budget, x_r, y_f):
    d_r = issued_r(u, lam, budget)
    return u * o_r + y_f * d_r / (x_r + d_r)


def solve_expand(ft_out, o_r, lam, budget, x_r, y_f):
    lo, hi = mpf(0), ft_out / o_r + 1
    for _ in range(600):
        mid = (lo + hi) / 2
        if expansion_out(mid, o_r, lam, budget, x_r, y_f) < ft_out:
            lo = mid
        else:
            hi = mid
    return hi


def exit_fiat(x, x_r, y_f, p_r):
    return y_f * x / (x_r - x) + x * p_r


def main() -> int:
    mode = sys.argv[1]
    args = [mpf(a) / WAD for a in sys.argv[2:]]
    if mode == "expand":
        out = solve_expand(*args)
    elif mode == "exit":
        out = exit_fiat(*args)
    else:
        raise SystemExit("unknown mode " + mode)
    print("0x" + format(int(out * WAD), "064x"))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
