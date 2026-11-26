#!/usr/bin/env python3
"""Differential reference for src/lib/OtcLib.sol's fills, given the clearing price.

Mirrors `_fillForward`/`_bookForward` and `_fillReverse`/`_bookReverse`
(OtcLib.sol) and `CoreLib.splitFee`, on exact integer arithmetic: every
OtcLib quantity is a floor or a ceiling of an integer ratio, never an
irrational root, so this replays the contract's own composition rather than
approximating it. Reuses `genesis_math.py`'s construction for the Z_F floor
level, since `OtcLib._floorZF` recomputes genesis from the registration
parameters exactly as that reference already verifies independently.

The reference takes the clearing price as one input. Which price a door
clears at, and whether it fills at all (the door price, the street and mint
prices, the 10 bps band, the reverse mark, the stale and pending rate gates),
is `OtcLib._quote`; `OtcPricing.t.sol` and `Otc.t.sol` test it. This reference
checks what a fill does with a price: the cap, the floor margin, the fee, the
split and the booked amounts. A price of zero is a fall-through.

`tryForwardExactOut`/`tryReverseExactOut` are thin wrappers over the same two
fills: they gross up a TARGET output into the `usdIn`/`fiatIn` that would
deliver at least it (`VARQMath.grossUp`, both steps rounding UP, since
undershooting the target is the one thing an exact-out door cannot do), run
the exact-in fill unchanged, and refund the surplus a ceiling can produce
back to its ledger rather than handing it to the caller. `forward_exact_out`/
`reverse_exact_out` below replay exactly that: the same `forward`/`reverse`
call, then the same clip.

Usage (price is the clearing price, WAD):
    otc_fill.py forward <provision> <genesisOr> <genesisPremium> <buffer> \
        <floorZFWad> <zF> <gamma> <price> <usdIn> <totalShares> <alphaBps>
    otc_fill.py reverse <hU> <gamma> <price> <fiatIn> <totalShares> <alphaBps>
    otc_fill.py forward_exact_out <provision> <genesisOr> <genesisPremium> \
        <buffer> <floorZFWad> <zF> <gamma> <price> <ftOut> <totalShares> \
        <alphaBps>
    otc_fill.py reverse_exact_out <hU> <gamma> <price> <usdcOut> \
        <totalShares> <alphaBps>

Prints ABI-encoded (uint256[6]):
    [filled, fee, alphaShare, betaShare, otcFtOrOtcUsdc, status]
Fields are zero when status is nonzero, since the contract returns (0, 0)
before computing the rest. `filled`/`fee`/`alphaShare`/`betaShare` are what
the fill actually booked (unclipped); `otcFtOrOtcUsdc` is the exact-out
door's own return, already clipped to the target.

    status 1: no clearing price (price == 0), the door does not fill
    status 4: nothing fillable (filled == 0, the cap or the input is zero)
"""
import sys

WAD = 10**18
USDC_TO_WAD = 10**12
SSAMM_MINIMUM_LIQUIDITY = 1000  # ssAMMHook.sol's SSAMM_MINIMUM_LIQUIDITY
BPS = 10_000
IOTA = WAD // 10


def _floor(numerator, denominator):
    return numerator // denominator  # exact floor for non-negative Python ints


def _ceil(numerator, denominator):
    return -(-numerator // denominator)  # exact ceil for non-negative Python ints


def _genesis_zf(provision, o_r, i_r, zeta):
    """GenesisMath.construct's Z_F, replaying genesis_math.py's own composition."""
    one_minus_zeta = WAD - zeta
    x_r = _floor(one_minus_zeta * provision, WAD)
    f0 = _floor(x_r * o_r, WAD)
    y_f = _floor(i_r * x_r, WAD)
    if y_f == 0:
        raise ValueError("ZeroPoolLeg: the registration itself would have reverted")
    w_f = _floor(_floor(IOTA * provision, WAD) * (o_r + i_r), WAD)
    claims = y_f + w_f
    if claims > f0:
        raise ValueError("Infeasible: the registration itself would have reverted")
    return f0 - claims


def _split_fee(fee, total_shares, alpha_bps):
    live_shares = total_shares - SSAMM_MINIMUM_LIQUIDITY if total_shares > SSAMM_MINIMUM_LIQUIDITY else 0
    share_bps = BPS if live_shares == 0 else alpha_bps
    alpha_share = _floor(fee * share_bps, BPS)
    beta_share = fee - alpha_share  # beta = 1 - alpha, derived rather than stored
    return alpha_share, beta_share


def forward(provision, o_r, genesis_premium, buffer, floor_zf_wad, z_f, gamma, price, usd_in, total_shares, alpha_bps):
    if price == 0:
        return (0, 0, 0, 0, 0, 1)
    p = price

    genesis_zf = _genesis_zf(provision, o_r, genesis_premium, buffer)
    floor_level = _floor(floor_zf_wad * genesis_zf, WAD)
    held = floor_level + p // 10**6  # one raw USDC unit's worth of fiat, at this leg's price
    backed = z_f - held if z_f > held else 0
    cap = _floor(_floor(backed * WAD, p) * WAD, WAD - gamma) // USDC_TO_WAD

    filled = usd_in if usd_in < cap else cap
    if filled == 0:
        return (0, 0, 0, 0, 0, 4)

    fee = _ceil(filled * gamma, WAD)
    alpha_share, beta_share = _split_fee(fee, total_shares, alpha_bps)
    ft_out = _floor((filled - fee) * USDC_TO_WAD * p, WAD)
    return (filled, fee, alpha_share, beta_share, ft_out, 0)


def reverse(h_u, gamma, price, fiat_in, total_shares, alpha_bps):
    if price == 0:
        return (0, 0, 0, 0, 0, 1)
    p = price

    cap = _floor(p * h_u, 10**6)
    filled = fiat_in if fiat_in < cap else cap
    if filled == 0:
        return (0, 0, 0, 0, 0, 4)

    gross = _floor(filled * WAD, p) // USDC_TO_WAD
    fee = _ceil(gross * gamma, WAD)
    alpha_share, beta_share = _split_fee(fee, total_shares, alpha_bps)
    usdc_out = gross - fee
    return (filled, fee, alpha_share, beta_share, usdc_out, 0)


def forward_exact_out(
    provision, o_r, genesis_premium, buffer, floor_zf_wad, z_f, gamma, price, ft_out, total_shares, alpha_bps
):
    if price == 0:
        return (0, 0, 0, 0, 0, 1)
    p = price

    net_usd = _ceil(ft_out * 10**6, p)
    usd_in = _ceil(net_usd * WAD, WAD - gamma)

    filled, fee, alpha_share, beta_share, otc_ft, status = forward(
        provision, o_r, genesis_premium, buffer, floor_zf_wad, z_f, gamma, price, usd_in, total_shares, alpha_bps
    )
    if status != 0:
        return (filled, fee, alpha_share, beta_share, otc_ft, status)
    if otc_ft > ft_out:
        otc_ft = ft_out  # the surplus a ceiling can over-deliver refunds to Z_F, not to the caller
    return (filled, fee, alpha_share, beta_share, otc_ft, 0)


def reverse_exact_out(h_u, gamma, price, usdc_out, total_shares, alpha_bps):
    if price == 0:
        return (0, 0, 0, 0, 0, 1)
    p = price

    grossed = _ceil(usdc_out * WAD, WAD - gamma)
    fiat_in = _ceil(grossed * p, 10**6)

    filled, fee, alpha_share, beta_share, otc_usdc, status = reverse(
        h_u, gamma, price, fiat_in, total_shares, alpha_bps
    )
    if status != 0:
        return (filled, fee, alpha_share, beta_share, otc_usdc, status)
    if otc_usdc > usdc_out:
        otc_usdc = usdc_out  # the surplus a ceiling can over-deliver refunds to H_U, not to the caller
    return (filled, fee, alpha_share, beta_share, otc_usdc, 0)


def main():
    mode = sys.argv[1]
    args = [int(a) for a in sys.argv[2:]]
    if mode == "forward":
        words = forward(*args)
    elif mode == "reverse":
        words = reverse(*args)
    elif mode == "forward_exact_out":
        words = forward_exact_out(*args)
    elif mode == "reverse_exact_out":
        words = reverse_exact_out(*args)
    else:
        raise ValueError("mode must be 'forward', 'reverse', 'forward_exact_out' or 'reverse_exact_out'")
    sys.stdout.write("0x" + "".join(format(word, "064x") for word in words))


if __name__ == "__main__":
    main()
