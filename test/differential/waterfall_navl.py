#!/usr/bin/env python3
"""Differential reference for the registry-wide NAV read (WaterfallLib.navWad,
floored by MetaVifi.navL).

Mirrors the exact integer arithmetic of both: `_marks`'s two WAD marks (what one currency's
vpAMM position is worth, and what its parked books are worth, both over the single
denominator `D = P_R + rho`) and the registry sum of the float, fee buckets and headroom.
A terminated entry contributes nothing: its `NAV_LP` collapsed to the float at the touch, and
what its `S_U` and `B_U` still hold is the user claim and the rent (Definition 11).
The sum stays in WAD until the final conversion to raw USDC units.

The vpAMM position maths are the SAME closed-form `SqrtPriceMath` formulas
`termination_terminate.py` already verified against real on-chain data (this file
duplicates the one helper it needs rather than importing, matching this repo's other
differential scripts, each self-contained). `rho` is a live price read (the vpAMM's current
`sqrtPriceX96`, squared), not a solved invariant -- unlike `ssAMMMath.d`, nothing here is
iterative, and nothing here touches the ssAMM at all.

Usage:
    waterfall_navl.py <aU> <count> \
        [<sqrtLower> <sqrtUpper> <sqrtPriceX96> <liquidity> <ftIsCurrency0> \
         <ftSupply> <rtSupply> <zF> <zR> <sU> <hU> <qU> <terminated>] * count

Prints ABI-encoded (uint256): navL's total.
"""
import sys

WAD = 10**18
Q96 = 1 << 96
USDC_TO_WAD = 10**12


def _floor(numerator, denominator):
    return numerator // denominator  # exact floor for non-negative Python ints


def _amount0_for_liquidity(sqrt_a, sqrt_b, liquidity):
    if sqrt_a > sqrt_b:
        sqrt_a, sqrt_b = sqrt_b, sqrt_a
    numerator1 = liquidity << 96
    numerator2 = sqrt_b - sqrt_a
    return _floor(_floor(numerator1 * numerator2, sqrt_b), sqrt_a)


def _amount1_for_liquidity(sqrt_a, sqrt_b, liquidity):
    if sqrt_a > sqrt_b:
        sqrt_a, sqrt_b = sqrt_b, sqrt_a
    return _floor(liquidity * (sqrt_b - sqrt_a), Q96)


def _reserves(sqrt_lower, sqrt_upper, sqrt_price, liquidity, ft_is_currency0):
    # In range (the only branch any registered VFE's full-range position reaches in
    # practice): amount0 over [price, upper], amount1 over [lower, price].
    amount0 = _amount0_for_liquidity(sqrt_price, sqrt_upper, liquidity)
    amount1 = _amount1_for_liquidity(sqrt_lower, sqrt_price, liquidity)
    rt_amt, ft_amt = (amount1, amount0) if ft_is_currency0 else (amount0, amount1)
    return rt_amt, ft_amt


def _rho(sqrt_price, ft_is_currency0):
    if ft_is_currency0:
        # Fiat first: the reciprocal from the sqrt price directly, rounded up (the core's exact value).
        return -(-(WAD << 192) // (sqrt_price * sqrt_price))
    price_x96 = _floor(sqrt_price * sqrt_price, Q96)
    return _floor(price_x96 * WAD, Q96)  # amount1 per amount0, WAD


def _marks(sqrt_lower, sqrt_upper, sqrt_price, liquidity, ft_is_currency0, ft_supply, rt_supply, z_f, z_r):
    if rt_supply == 0:
        return 0, 0
    rt_amt, ft_amt = _reserves(sqrt_lower, sqrt_upper, sqrt_price, liquidity, ft_is_currency0)
    rho = _rho(sqrt_price, ft_is_currency0)
    p_r = _floor(ft_supply * WAD, rt_supply)
    d = p_r + rho
    position = _floor(rt_amt * rho, d) + _floor(ft_amt * WAD, d)
    parked = _floor(z_r * rho, d) + _floor(z_f * WAD, d)
    return position, parked


def nav_l(a_u, currencies):
    total = a_u * USDC_TO_WAD
    for c in currencies:
        (sqrt_lower, sqrt_upper, sqrt_price, liquidity, ft_is_currency0, ft_supply, rt_supply, z_f, z_r, s_u, h_u, q_u, dead) = c
        if dead:
            continue
        position, parked = _marks(
            sqrt_lower, sqrt_upper, sqrt_price, liquidity, ft_is_currency0, ft_supply, rt_supply, z_f, z_r
        )
        headroom = s_u - (rt_supply // USDC_TO_WAD)
        total += (q_u + h_u + headroom) * USDC_TO_WAD + position + parked
    return total // USDC_TO_WAD


def main():
    a_u = int(sys.argv[1])
    count = int(sys.argv[2])
    rest = sys.argv[3:]
    stride = 13
    currencies = []
    for i in range(count):
        chunk = rest[i * stride : (i + 1) * stride]
        currencies.append(
            (
                int(chunk[0]),
                int(chunk[1]),
                int(chunk[2]),
                int(chunk[3]),
                chunk[4] in ("1", "true", "True"),
                int(chunk[5]),
                int(chunk[6]),
                int(chunk[7]),
                int(chunk[8]),
                int(chunk[9]),
                int(chunk[10]),
                int(chunk[11]),
                chunk[12] in ("1", "true", "True"),
            )
        )
    total = nav_l(a_u, currencies)
    sys.stdout.write("0x" + format(total, "064x"))


if __name__ == "__main__":
    main()
