#!/usr/bin/env python3
# High-precision reference for SSAMM.outFor, consumed over FFI by
# test/libraries/SSAMM.t.sol. Args: xSyn yRwa aSS fSS synToRwa amountIn, as
# integers (decimal strings); reserves and amounts 18d, aSS raw, fSS BPS,
# synToRwa 1 or 0. Prints floor(amountOut) as a 32-byte hex word (abi uint256).
#
# The model is the ViFi MSML reference (`src/Implementations/Python/ssamm.py`,
# `ss_d` / `ss_y`) carried at 60 digits instead of float64. Its amplification
# convention is the whitepaper's, `Ann = A n^n` - the same one SSAMM.sol binds -
# so a divergence here is arithmetic drift, never a convention mismatch.
#
# One deliberate difference: the contract takes a wei off the raw output before
# the fee, as Curve's `get_dy` does, so the book can never pay out more than it
# holds. The reference reproduces that subtraction rather than the continuous
# model's exact `dy`, since it is a rule of the row and not a rounding artifact.
import sys

from mpmath import findroot, mp, mpf

mp.dps = 60

xSyn, yRwa, aSS, fSS, syn_to_rwa, amount_in = (int(a) for a in sys.argv[1:7])
N = 2
BPS = 10_000


def ss_d(x, y, a):
    """The invariant, solved to full precision rather than by fixed iteration."""
    ann = mpf(a) * N**N
    s = mpf(x) + mpf(y)
    if s == 0:
        return mpf(0)
    return findroot(lambda d: ann * s + d - ann * d - d**3 / (N**N * mpf(x) * mpf(y)), s)


def ss_y(x_new, d, a):
    """The counter leg that restores `d`, as the positive root."""
    ann = mpf(a) * N**N
    b = mpf(x_new) + d / ann - d
    c = d**3 / (N**N * mpf(x_new) * ann)
    return (-b + (b * b + 4 * c) ** mpf(0.5)) / 2


d = ss_d(xSyn, yRwa, aSS)
in_reserve, out_reserve = (xSyn, yRwa) if syn_to_rwa else (yRwa, xSyn)
y_new = ss_y(in_reserve + amount_in, d, aSS)

dy = int(mpf(out_reserve) - y_new) - 1  # the wei that favors the book
out = dy - -(-dy * fSS // BPS)  # the skim ceils, so the residue stays in the book

print("0x" + hex(max(out, 0))[2:].zfill(64))
