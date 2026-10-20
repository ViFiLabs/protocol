#!/usr/bin/env python3
"""Differential reference for the collateral-driven close (src/lib/TerminationLib.sol::terminate).

Mirrors its exact integer arithmetic end to end: the full-range vpAMM
position's current reserves, the balanced pull that unwinds the WHOLE
position, the exercise of the protocol's own parked fiat against the parked
R book, the cancellation of both parked books, and the three-claim partition
of the escrow: the escrow keeps exactly the user claim `ceil(W_F / lockedD)`
and everything above it is the Vault's (ruling of 2026-10-08, release at the
touch).

The position maths (`LiquidityAmounts.getLiquidityForAmount0/1` and
`getAmount0/1ForLiquidity`) are not re-derived here: `v4-core`'s own
`SqrtPriceMath.getAmount0Delta`/`getAmount1Delta`, the formulas the real pool
removal actually runs, floor on `roundUp = false` with the IDENTICAL
`FullMath.mulDiv` expressions `LiquidityAmounts`' removal-side helpers use
(confirmed by reading both sources side by side), so one set of floor
formulas below stands in for both the test's own `reserves()` read and the
pool's own removal delta. `sqrtLower`/`sqrtUpper`/`sqrtPriceX96` arrive as
arguments, read on-chain by the caller, rather than re-deriving
`TickMath.getSqrtPriceAtTick` here: renting a read beats re-deriving canon.

`lockedD` IS a parameter: the user claim the escrow keeps is `W_F / lockedD`,
ceiled so the holders are never short, so it decides the release.

Usage:
    termination_terminate.py <sqrtLower> <sqrtUpper> <sqrtPriceX96> <liquidity> \
        <ftIsCurrency0> <ftSupply> <rtSupply> <zF> <zR> <sU> <hU> <qU> <aU> <lockedD>

Prints ABI-encoded (uint256[11]): [vaultTake, newAU, rGot, fGot, rExercised,
requiredF, usdcToHub, zRAfter, zFAfter, sUAfter, release].
"""
import sys

WAD = 10**18
Q96 = 1 << 96
USDC_TO_WAD = 10**12


def _floor(numerator, denominator):
    return numerator // denominator  # exact floor for non-negative Python ints


def _amount0_for_liquidity(sqrt_a, sqrt_b, liquidity):
    # SqrtPriceMath.getAmount0Delta(roundUp=false) == LiquidityAmounts.getAmount0ForLiquidity.
    if sqrt_a > sqrt_b:
        sqrt_a, sqrt_b = sqrt_b, sqrt_a
    numerator1 = liquidity << 96
    numerator2 = sqrt_b - sqrt_a
    return _floor(_floor(numerator1 * numerator2, sqrt_b), sqrt_a)


def _amount1_for_liquidity(sqrt_a, sqrt_b, liquidity):
    # SqrtPriceMath.getAmount1Delta(roundUp=false) == LiquidityAmounts.getAmount1ForLiquidity.
    if sqrt_a > sqrt_b:
        sqrt_a, sqrt_b = sqrt_b, sqrt_a
    return _floor(liquidity * (sqrt_b - sqrt_a), Q96)


def _amounts_for_liquidity(sqrt_price, sqrt_lower, sqrt_upper, liquidity):
    # In range (the only branch this VFE's full-range position reaches in practice):
    # amount0 over [price, upper], amount1 over [lower, price].
    amount0 = _amount0_for_liquidity(sqrt_price, sqrt_upper, liquidity)
    amount1 = _amount1_for_liquidity(sqrt_lower, sqrt_price, liquidity)
    return amount0, amount1


def _liquidity_for_amount0(sqrt_a, sqrt_b, amount0):
    if sqrt_a > sqrt_b:
        sqrt_a, sqrt_b = sqrt_b, sqrt_a
    intermediate = _floor(sqrt_a * sqrt_b, Q96)
    return _floor(amount0 * intermediate, sqrt_b - sqrt_a)


def _liquidity_for_amount1(sqrt_a, sqrt_b, amount1):
    if sqrt_a > sqrt_b:
        sqrt_a, sqrt_b = sqrt_b, sqrt_a
    return _floor(amount1 * Q96, sqrt_b - sqrt_a)


def terminate(
    sqrt_lower,
    sqrt_upper,
    sqrt_price,
    liquidity,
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
    # CoreLib.reserves(): the position's current legs, sorted by which currency is FT.
    amt0, amt1 = _amounts_for_liquidity(sqrt_price, sqrt_lower, sqrt_upper, liquidity)
    x_r, y_f = (amt1, amt0) if ft_is_currency0 else (amt0, amt1)
    w_f = ft_supply - y_f - z_f  # `:148`, S_F = W_F + Y_F + Z_F, snapshotted before the pull

    # LEG 1: AirlockLib.pullvpAMM(poolManager, c, xR), the whole position, balanced.
    r_wanted = x_r
    liq_pull = (
        _liquidity_for_amount1(sqrt_lower, sqrt_price, r_wanted)
        if ft_is_currency0
        else _liquidity_for_amount0(sqrt_price, sqrt_upper, r_wanted)
    )
    if liq_pull == 0:
        r_got, f_got = 0, 0
    else:
        # v4-core's actual modifyLiquidity prices a delta over [current price, upper] and
        # [lower, current price], exactly the in-range split `_amounts_for_liquidity` already
        # uses above -- NOT the full [lower, upper] range, which prices a position being
        # opened from scratch rather than one already straddling the live price.
        got0 = _amount0_for_liquidity(sqrt_price, sqrt_upper, liq_pull)
        got1 = _amount1_for_liquidity(sqrt_lower, sqrt_price, liq_pull)
        f_got, r_got = (got0, got1) if ft_is_currency0 else (got1, got0)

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
