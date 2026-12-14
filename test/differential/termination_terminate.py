#!/usr/bin/env python3
"""Differential reference for the collateral-driven close (src/lib/TerminationLib.sol::terminate).

Mirrors its exact integer arithmetic end to end: the vpAMM's live reserves
from the hook's ledger, the balanced withdrawal that unwinds the WHOLE pool,
the exercise of the protocol's own parked fiat against the parked R book, the
cancellation of both parked books, and the three-claim partition of the
escrow: the escrow keeps exactly the user claim `ceil(W_F / lockedD)` and
everything above it is the Vault's (ruling of 2026-10-08, release at the
touch).

The withdrawal is `vpAMMMath.withdrawSlice` on the whole redemption reserve:
the fiat leg is `floor(Y_F * rWanted / X_R)`, so taking every redemption token
takes every fiat token. The reserves arrive as arguments, read on-chain by the
caller from the hook's `reserves`. The price pair arrives too, so the argument
list matches `waterfall_navl.py`'s, and this script does not use it: `lockedD`
is the rate the caller read.

`lockedD` IS a parameter: the user claim the escrow keeps is `W_F / lockedD`,
ceiled so the holders are never short, so it decides the release.

Usage:
    termination_terminate.py <reserve0> <reserve1> <priceReserve0> <priceReserve1> \
        <ftIsCurrency0> <ftSupply> <rtSupply> <zF> <zR> <sU> <hU> <qU> <aU> <lockedD>

Prints ABI-encoded (uint256[11]): [vaultTake, newAU, rGot, fGot, rExercised,
requiredF, usdcToHub, zRAfter, zFAfter, sUAfter, release].
"""
import sys

WAD = 10**18
USDC_TO_WAD = 10**12


def _floor(numerator, denominator):
    return numerator // denominator  # exact floor for non-negative Python ints


def terminate(
    reserve0,
    reserve1,
    price_reserve0,
    price_reserve1,
    ft_is_currency0,
    ft_supply,
    rt_supply,
    z_f,
    z_r,
    s_u,
    h_u,
    q_u,
    a_u,
    locked_d,
):
    # CoreLib.reserves(): the pool's legs, sorted by which currency is FT.
    x_r, y_f = (reserve1, reserve0) if ft_is_currency0 else (reserve0, reserve1)
    w_f = ft_supply - y_f - z_f  # S_F = W_F + Y_F + Z_F, snapshotted before the pull

    # LEG 1: AirlockLib.pullvpAMM(poolManager, c, xR), the whole pool, balanced.
    r_wanted = x_r
    if r_wanted == 0:
        r_got, f_got = 0, 0
    else:
        r_got = r_wanted
        f_got = _floor(y_f * r_wanted, x_r)  # vpAMMMath.withdrawSlice

    z_r += r_got
    z_f += f_got

    # LEG 2: exercise from parked, bounded by both the fiat and the R book.
    rate = _floor(ft_supply * WAD, rt_supply)
    exercisable = _floor(z_f * WAD, rate)  # Z_F / P_R
    r_exercised = exercisable if exercisable < z_r else z_r
    required_f = _floor(r_exercised * rate, WAD)  # == Z_F, modulo one wei
    usdc_to_hub = r_exercised // USDC_TO_WAD
    z_r -= r_exercised
    z_f -= required_f
    s_u -= usdc_to_hub
    h_u += usdc_to_hub
    rt_supply -= r_exercised  # CoreLib.burn(c, requiredF, rExercised)

    # THE CANCELLATION: every parked R and the parked fiat dust leave supply (`:862`).
    rt_supply -= z_r
    z_r = 0
    z_f = 0

    # THE PARTITION: the escrow keeps the user claim, ceiled; the rest is the Vault's share and
    # collapses to the float with Q_U and H_U; B_U (not named here) stays put. A user claim over
    # the escrow releases nothing and leaves S_U where it stood.
    user_claim = -((-w_f * 10**6) // locked_d)  # ceil(W_F * 1e6 / lockedD)
    release = s_u - user_claim if s_u > user_claim else 0
    vault_take = q_u + h_u + release
    s_u -= release
    new_a_u = a_u + vault_take

    return (
        vault_take,
        new_a_u,
        r_got,
        f_got,
        r_exercised,
        required_f,
        usdc_to_hub,
        z_r,
        z_f,
        s_u,
        release,
    )


def main():
    args = [int(a) for a in sys.argv[1:5]] + [sys.argv[5] in ("1", "true", "True")] + [
        int(a) for a in sys.argv[6:]
    ]
    words = terminate(*args)
    sys.stdout.write("0x" + "".join(format(word, "064x") for word in words))


if __name__ == "__main__":
    main()
