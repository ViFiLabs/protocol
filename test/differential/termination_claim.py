#!/usr/bin/env python3
"""Differential reference for the senior claim (src/lib/TerminationLib.sol::claimFiat).

Mirrors its exact integer arithmetic: the R burnt at the live supply ratio
P_R, clamped to the parked book Z_R on the last claim (the rounding cliff
TerminationLib.sol's own comment documents as MEASURED -- "claiming the last
of a currency's fiat underflowed c.zR by dust, which would have stranded the
final holder permanently" -- and why the clamp is right and a revert would
not be), and the USDC paid out at the frozen `lockedD`, floored to 6dp and
bounded by the escrow `S_U`.

Usage:
    termination_claim.py <ftSupply> <rtSupply> <zR> <lockedD> <sU> <fiatAmount>

Prints ABI-encoded (uint256[3]): [usdcOut, rBurnt, status].
    status 1: ClaimExceedsEscrow (usdcOut > sU)
"""
import sys

WAD = 10**18
USDC_TO_WAD = 10**12


def _floor(numerator, denominator):
    return numerator // denominator  # exact floor for non-negative Python ints


def claim_fiat(ft_supply, rt_supply, z_r, locked_d, s_u, fiat_amount):
    p_r = _floor(ft_supply * WAD, rt_supply)
    r_burnt = _floor(fiat_amount * WAD, p_r)
    parked = z_r
    if r_burnt > parked:
        r_burnt = parked  # the last-claim clamp: canon's SENIOR claim must always be collectible
    usdc_out = _floor(fiat_amount * WAD, locked_d) // USDC_TO_WAD
    if usdc_out > s_u:
        return (0, 0, 1)
    return (usdc_out, r_burnt, 0)


def main():
    args = [int(a) for a in sys.argv[1:]]
    words = claim_fiat(*args)
    sys.stdout.write("0x" + "".join(format(word, "064x") for word in words))


if __name__ == "__main__":
    main()
