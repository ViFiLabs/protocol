#!/usr/bin/env python3
"""Differential reference for the gain branch of WaterfallLib.markYield (_markGain).

Mirrors the pro-rata split of a recognized AYC gain across every LIVE
(non-terminated) currency, `share_i = floor(gain * E_U(i) / eTotal)` with
`E_U(i) = S_U(i) + H_U(i) + Q_U(i) + B_U(i)` (canon's escrow identity,
`core-maths.md:147`), on exact integer arithmetic -- every quantity here is a
floor of an integer ratio, never an irrational root.

Scoped to the gain branch's single-pass split only. `_absorbStage` (the loss
branch's Vault claim, stages 1-2) adds a SECOND pass that sweeps what the
proportional pass's per-currency caps left behind, in registration order --
a materially different mechanic, not modelled here.

Usage:
    waterfall_mark_gain.py <gain> <escrow_1> <terminated_1 0|1> \
        [<escrow_2> <terminated_2 0|1> ...]

Prints ABI-encoded (uint256[N+1]): [share_1, ..., share_N, y], where `y` is
the sum of the shares actually booked (the floored total recognized).
"""
import sys


def _floor(numerator, denominator):
    return numerator // denominator  # exact floor for non-negative Python ints


def mark_gain(gain, escrows, terminated):
    e_total = sum(e for e, t in zip(escrows, terminated) if not t)
    if e_total == 0:
        return ([0] * len(escrows), 0)
    shares = []
    y = 0
    for e, t in zip(escrows, terminated):
        if t:
            shares.append(0)
            continue
        share = _floor(gain * e, e_total)
        shares.append(share)
        y += share
    return (shares, y)


def main():
    args = sys.argv[1:]
    gain = int(args[0])
    rest = [int(a) for a in args[1:]]
    escrows = rest[0::2]
    terminated = [bool(t) for t in rest[1::2]]

    shares, y = mark_gain(gain, escrows, terminated)
    words = shares + [y]
    sys.stdout.write("0x" + "".join(format(word, "064x") for word in words))


if __name__ == "__main__":
    main()
