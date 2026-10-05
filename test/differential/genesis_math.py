#!/usr/bin/env python3
"""Differential reference for src/math/GenesisMath.sol.

Unlike ssamm_math.py, whose invariant is irrational and needs a 50-digit root
finder, every quantity GenesisMath computes is a RATIONAL floor: five products
over 1e18 and one subtraction. So this reference is exact integer arithmetic on
fractions, not a numerical approximation, and unlike a blind replay of the
Solidity op order each field is re-derived from the canon definitions (CM 5.8
Definition 10) and floored once per canon step, in the order canon composes them:

    X_R = (1 - zeta) * provision          the seeded R, all of S_R
    F_0 = X_R * O_R                       the whole fiat mint
    Y_F = I_R * X_R                       the parallel-price seeding rule
    W_F = iota * provision * (O_R + I_R)  the Issuer obligation
    C_U = zeta * provision                the buffer
    Z_F = F_0 - Y_F - W_F                 parked, >= 0 by Proposition 7(iii)

The two refusals, decided in the contract's own order:

    status 1: Y_F floors to zero (ZeroPoolLeg, errata E-10's second door)
    status 2: Y_F + W_F > F_0 (Infeasible, Proposition 7(iii)

A swapped operand (O_R for I_R in Y_F, the historical seeding-at-O_R bug the
library's own header warns about) or a moved floor disagrees with the contract on
some input. The grid in GenesisMath.t.sol holds both sides of the feasibility
cliff, where the floors decide which side an input lands on: at Example 5's
numbers the RATIONAL boundary sits at I_R = 14.727, and the floored construction
admits its integer floor (1620e18 / 110 wei) and refuses one wei more -- the
rounding cliff is real and both edges of it are pinned.

Usage:
    genesis_math.py <provision_wad> <oR_wad> <iR_wad> <zeta_wad>

Prints ABI-encoded (uint256[7]): [xR, f0, yF, wF, zF, cU, status]. Fields are
zero when the status is nonzero, since the contract reverts before computing the
rest.
"""
import sys
from fractions import Fraction

WAD = 10 ** 18
IOTA = WAD // 10


def _floor(value: Fraction) -> int:
    # Fractions are exact, so this floor is exact. That is the whole point.
    return value.numerator // value.denominator


def construct(provision, o_r, i_r, zeta):
    """One genesis, as the contract computes it, on exact rationals."""
    one_minus_zeta = WAD - zeta
    x_r = _floor(Fraction(one_minus_zeta * provision, WAD))
    f0 = _floor(Fraction(x_r * o_r, WAD))
    y_f = _floor(Fraction(i_r * x_r, WAD))
    if y_f == 0:
        return (0, 0, 0, 0, 0, 0, 1)
    w_f = _floor(Fraction(_floor(Fraction(IOTA * provision, WAD)) * (o_r + i_r), WAD))
    c_u = _floor(Fraction(zeta * provision, WAD))
    claims = y_f + w_f
    if claims > f0:
        return (0, 0, 0, 0, 0, 0, 2)
    return (x_r, f0, y_f, w_f, f0 - claims, c_u, 0)


def main() -> None:
    provision, o_r, i_r, zeta = (int(arg) for arg in sys.argv[1:5])
    words = construct(provision, o_r, i_r, zeta)
    sys.stdout.write("0x" + "".join(format(word, "064x") for word in words))


if __name__ == "__main__":
    main()
