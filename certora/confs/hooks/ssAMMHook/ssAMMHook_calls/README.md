Run settings: what each call of the stable pool books, when it is refused, and the curve's math.

Files:
- `access_control.conf`: only the PoolManager gets through the pool's callbacks.
- `access_control_callbacks_out.conf`: runs seven access rules, the refusing callbacks left out.
- `high_level.conf`: how swaps, deposits, payouts, rent and sweeps move the pool's invariant, reserves, shares and rent.
- `high_level_callbacks_out.conf`: runs the core balance rule, the refusing callbacks left out.
- `high_level_calls.conf`: the hook's flags and replies, fee override, rent settlement, minima and a zero swap.
- `high_level_refused_leg_doors.conf`: the escrow sums after a payout or claim whose token may refuse one leg.
- `high_level_refusing_fiat.conf`: whether a payout or book claim pays the FT leg when the rwaFiat refuses the owner.
- `high_level_refusing_fiat_admitted.conf`: a book claim's FT leg when the rwaFiat refuses, pool key as bound.
- `high_level_refusing_fiat_admitted_control.conf`: a ripe payout's FT leg when the rwaFiat refuses, pool key as bound,
  control.
- `high_level_swap_rounding.conf`: a swap pays at most the curve's output and charges at least its input.
- `reachability.conf`: swaps, openings, funding, payouts and sweeps of the pool that can go through.
- `reverts.conf`: when the pool and its hook refuse a call, and three calls that must go through.
- `reverts_three_wei_raise.conf`: a swap whose solved reserve leaves the invariant short, even three units higher, is
  refused.
- `stableswap_slice.conf`: the StableSwap curve's math, mulDiv bracketed by its two products.
- `stableswap_slice_equal_reserves.conf`: the equal-reserves rule alone, mulDiv bracketed with two exact cases.
- `stableswap_slice_invariant.conf`: the StableSwap invariant in its reserves, mulDiv bracketed by its two products.
