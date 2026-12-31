What each call of the stable pool books, when it is refused, and the curve's math.

Files:
- `ssAMMHook_access_control.spec`: who may move the pool's reserves, shares, locks and rent, and get through its pool
  callbacks.
- `ssAMMHook_access_control_callbacks_out_run.spec`: runs seven access rules, the refusing callbacks left out.
- `ssAMMHook_high_level.spec`: how swaps, deposits, payouts, rent and sweeps move the pool's invariant, reserves, shares
  and rent.
- `ssAMMHook_high_level_callbacks_out_run.spec`: runs the core balance rule, the refusing callbacks left out.
- `ssAMMHook_high_level_calls.spec`: the hook's permission flags and replies, fee override, rent settlement, the payout
  and swap minima and a zero swap.
- `ssAMMHook_high_level_refused_leg_doors.spec`: the escrow and claims books after an exit or escrow claim whose leg a
  token may refuse.
- `ssAMMHook_high_level_refusing_fiat.spec`: a payout or book claim pays the FT leg if the rwaFiat refuses the owner,
  and can pay both legs if both pay.
- `ssAMMHook_high_level_refusing_fiat_admitted_run.spec`: runs the FT leg of a payout and a claim when the rwaFiat
  refuses, the hook as its writers leave it.
- `ssAMMHook_high_level_swap_rounding.spec`: a swap pays at most the curve's output and charges at least its input.
- `ssAMMHook_reachability.spec`: the PoolManager and the core can swap through, open, fund, pay out of and sweep the
  stable pool.
- `ssAMMHook_reverts.spec`: when the stable pool and its hook refuse a call, entry by entry, and the rent settlement and
  ripe payout that go through, as does the theta read.
- `ssAMMHook_stableswap_slice.spec`: the StableSwap maths at tiny reserves: monotone, bounded, solvable, exact at equal
  reserves.
- `ssAMMHook_stableswap_slice_equal_reserves_run.spec`: the equal-reserves rule alone, mulDiv bracketed with two exact
  cases.
- `ssAMMHook_stableswap_slice_run.spec`: runs the slice's rules, mulDiv bracketed by products.
