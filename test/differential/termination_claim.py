#!/usr/bin/env python3
"""Differential reference for the senior claim (src/lib/TerminationLib.sol::claimFiat).

Mirrors its exact integer arithmetic: the USDC paid out at the frozen
`lockedD`, floored to 6dp with the residue protocol-side, and bounded by the
escrow `S_U`. No R moves: the touch cancelled every parked R and set the escrow
to the user claim `ceil(W_F / lockedD)` (ruling of 2026-10-08, release at the
touch), so a claim burns the holder's fiat and pays dollars, and that is all.

Usage:
    termination_claim.py <lockedD> <sU> <fiatAmount>

Prints ABI-encoded (uint256[3]): [usdcOut, rBurnt, status].
    rBurnt is always 0; the word is kept because `Claimed` keeps the field.
    status 1: ClaimExceedsEscrow (usdcOut > sU)
"""
import sys

WAD = 10**18
USDC_TO_WAD = 10**12


def _floor(numerator, denominator):
    return numerator // denominator  # exact floor for non-negative Python ints


def claim_fiat(locked_d, s_u, fiat_amount):
    usdc_out = _floor(fiat_amount * WAD, locked_d) // USDC_TO_WAD
    if usdc_out > s_u:
        return (0, 0, 1)
    return (usdc_out, 0, 0)


def main():
    args = [int(a) for a in sys.argv[1:]]
    words = claim_fiat(*args)
    sys.stdout.write("0x" + "".join(format(word, "064x") for word in words))


if __name__ == "__main__":
    main()
