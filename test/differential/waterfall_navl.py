#!/usr/bin/env python3
"""Differential reference for the registry-wide NAV read (WaterfallLib.navWad,
floored by MetaVifi.navL).

Mirrors the exact integer arithmetic of both: `_marks`'s two WAD marks (what one currency's
vpAMM reserves are worth, and what its parked books are worth, both over the single
denominator `D = P_R + rho`) and the registry sum of the float, fee buckets and headroom.
A terminated entry contributes nothing: its `NAV_LP` collapsed to the float at the touch, and
what its `S_U` and `B_U` still hold is the user claim and the rent (Definition 11).
The sum stays in WAD until the final conversion to raw USDC units.

The pool's reserves are the hook's ledger, passed in key order, and `rho` is the hook's price pair read as
`ceil(Y_F * 1e18 / X_R)`, the same helper `vpAMMMath.rhoOf` the core uses. Nothing here is iterative, and
nothing here touches the ssAMM at all.

Usage:
    waterfall_navl.py <aU> <count> \
        [<reserve0> <reserve1> <priceReserve0> <priceReserve1> <ftIsCurrency0> \
         <ftSupply> <rtSupply> <zF> <zR> <sU> <hU> <qU> <terminated>] * count

Prints ABI-encoded (uint256): navL's total.
"""
import sys

WAD = 10**18
USDC_TO_WAD = 10**12


def _floor(numerator, denominator):
    return numerator // denominator  # exact floor for non-negative Python ints


def _reserves(reserve0, reserve1, ft_is_currency0):
    rt_amt, ft_amt = (reserve1, reserve0) if ft_is_currency0 else (reserve0, reserve1)
    return rt_amt, ft_amt


def _rho(price_reserve0, price_reserve1, ft_is_currency0):
    # vpAMMMath.rhoOf: fiat per redemption token over the price pair, rounded up.
    x_r, y_f = (price_reserve1, price_reserve0) if ft_is_currency0 else (price_reserve0, price_reserve1)
    return -(-(y_f * WAD) // x_r)


def _marks(reserve0, reserve1, price_reserve0, price_reserve1, ft_is_currency0, ft_supply, rt_supply, z_f, z_r):
    if rt_supply == 0:
        return 0, 0
    rt_amt, ft_amt = _reserves(reserve0, reserve1, ft_is_currency0)
    rho = _rho(price_reserve0, price_reserve1, ft_is_currency0)
    p_r = _floor(ft_supply * WAD, rt_supply)
    d = p_r + rho
    position = _floor(rt_amt * rho, d) + _floor(ft_amt * WAD, d)
    parked = _floor(z_r * rho, d) + _floor(z_f * WAD, d)
    return position, parked


def nav_l(a_u, currencies):
    total = a_u * USDC_TO_WAD
    for c in currencies:
        (reserve0, reserve1, price_reserve0, price_reserve1, ft_is_currency0, ft_supply, rt_supply, z_f, z_r, s_u, h_u, q_u, dead) = c
        if dead:
            continue
        position, parked = _marks(
            reserve0, reserve1, price_reserve0, price_reserve1, ft_is_currency0, ft_supply, rt_supply, z_f, z_r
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
