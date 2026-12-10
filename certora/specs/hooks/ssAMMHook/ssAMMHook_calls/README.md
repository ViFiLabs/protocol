# The stable pool's hook

The ssAMM hook runs the Guarantors' stable pool on the StableSwap curve: swaps through the PoolManager, deposits,
withdrawals, rent and sweeps through the core. These rules state who may move its reserves, shares, locks and rent,
what each call books, when the hook refuses a call, and the curve's maths.

- `ssAMMHook_access_control.spec`: who may move the pool's reserves, shares, locks and rent, and get through its pool callbacks.
- `ssAMMHook_high_level.spec`: how swaps, deposits, payouts, rent and sweeps move the pool's invariant, reserves, shares and rent.
- `ssAMMHook_unit_tests.spec`: the hook's permission flags and replies, fee override, rent settlement and the payout and swap minima.
- `ssAMMHook_unit_tests_refusing_fiat.spec`: whether a payout or book claim pays the FT leg when the rwaFiat refuses the owner, and that both legs can be paid if both pay.
- `ssAMMHook_unit_tests_refusing_fiat_admitted_run.spec`: that both pay the FT leg when the rwaFiat refuses, the hook as written.
- `ssAMMHook_unit_tests_swap_rounding.spec`: a swap pays out at most the curve's output and charges at least its input, at each token's scale.
- `ssAMMHook_unit_tests_zero_amount.spec`: a swap that specifies zero pays out nothing from the pool.
- `ssAMMHook_reverts.spec`: when the pool and its hook refuse a call, entry by entry, and a rent settlement that never fails.
- `ssAMMHook_reverts_ripe_exit.spec`: a valueless core payout to a ripe owner, deadline ahead and no minima, never fails within limits.
- `ssAMMHook_reachability.spec`: the PoolManager and the core can swap through, open, fund, pay out of and sweep the pool.
- `ssAMMHook_reachability_last_correction.spec`: the PoolManager can carry a fixed-input swap whose solved reserve needs the final correction.
- `ssAMMHook_stableswap_slice.spec`: the StableSwap maths at tiny reserves: monotone, bounded, solvable, exact at equal reserves.
- `ssAMMHook_stableswap_slice_run.spec`: runs those rules, mulDiv bracketed by its two products.
- `ssAMMHook_stableswap_slice_equal_reserves_run.spec`: the equal-reserves rule alone, mulDiv bracketed with two exact cases.
