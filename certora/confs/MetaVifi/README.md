Run settings: the core, MetaVifi, one folder per topic of its rules.

Folders:
- `MetaVifi_access_and_reach/`: run settings: who may move each piece of the core's state, and which of its calls can go
  through.
- `MetaVifi_currency_pair/`: run settings: the core's invariants and transitions with two currencies registered, stated
  for each of the two.
- `MetaVifi_currency_pair_termination/`: run settings: the two-currency rules at the mark and termination calls.
- `MetaVifi_depth/`: run settings: what a depth removal pulls and moves, and a currency's liquid capacity.
- `MetaVifi_genesis/`: run settings: what a currency's registration takes, opens and refuses, and what an unregistered
  id holds.
- `MetaVifi_high_level/`: run settings: one operation end to end: the books an expansion, an exit or a hub move changes,
  and by how much.
- `MetaVifi_high_level_depth/`: run settings: a depth addition, a depth removal or a venue deployment end to end.
- `MetaVifi_high_level_expansion/`: run settings: an expansion and a mint end to end: fee, rounding, funding rate and
  headroom.
- `MetaVifi_high_level_float/`: run settings: draws, manager fees, hub moves and reservations against the float an
  unbooked loss leaves.
- `MetaVifi_high_level_vault/`: run settings: the vault's calls into the core: fees, payouts, a Curator's defend and the
  liquidity report.
- `MetaVifi_math/`: run settings: the protocol's own math: funding legs, genesis sums, the protocol rate and pool
  balances.
- `MetaVifi_math_exit/`: run settings: the size of an exit against the exact root of its equation, and what its rounding
  leaves.
- `MetaVifi_math_funded_rate/`: run settings: the funded rate of an expansion or a mint: its cap, its floor and its
  subsidy.
- `MetaVifi_otc/`: run settings: the OTC desk: what each fill books, the fee it pays, and when it fills nothing.
- `MetaVifi_otc_band/`: run settings: what the desk's band on nav can do to a fill.
- `MetaVifi_otc_round_trip/`: run settings: a forward and a reverse desk fill across a print in one block.
- `MetaVifi_otc_stale_rate/`: run settings: the desk's fills while the currency's rate is stale.
- `MetaVifi_raise/`: run settings: the raise: how the core meets an unbooked loss past the vault's claim.
- `MetaVifi_reverts/`: run settings: when a call of the core must fail, and when it must go through.
- `MetaVifi_reverts_redeemers_refused/`: run settings: what the core pays out while its liquidity report has the vault
  refuse redeemers.
- `MetaVifi_state/`: run settings: what holds in every reachable state of the core, and which of its states never change
  back.
- `MetaVifi_state_clocks/`: run settings: how a theta clock's records fit together in every reachable state.
- `MetaVifi_state_ledger/`: run settings: the core's float, USDC cover, headroom and token invariants, by function.
- `MetaVifi_state_variable_transitions/`: run settings: which calls may move each of the core's books, and in which
  direction.
- `MetaVifi_swapmath_step/`: run settings: Uniswap v4's one-step swap pricing, on copies a script holds equal to the v4
  code.
- `MetaVifi_swaps/`: run settings: what a swap collects, books and burns through the core.
- `MetaVifi_termination/`: run settings: a currency's end: what a declared or enforced termination takes and how its
  close moves the escrow.
- `MetaVifi_termination_theta/`: run settings: the theta clock: when a termination falls due, and how pauses, dips and
  lifts move it.
- `MetaVifi_termination_valid_state/`: run settings: the core's invariants and transitions at the mark and termination
  calls.
- `MetaVifi_usdc_doors/`: run settings: the core's USDC, float, fee books and tokens at the swaps, marks, terminations
  and registrations.
- `MetaVifi_venues/`: run settings: the yield venues: what a mark, a payout, a listing or a write-down does to each.
- `MetaVifi_venues_ayc/`: run settings: a venue's cap and read, and a raise that writes a loss down across venues.
- `MetaVifi_venues_payable/`: run settings: whether a payout goes through while idle USDC and what the venues can pay
  cover it.
- `MetaVifi_venues_silent/`: run settings: what a mark does to the watermark and freeze clock of a venue that does not
  answer.
- `MetaVifi_yield_and_loss/`: run settings: the yield mark: how it books a venue's gain, and the order in which a loss
  is met.
- `MetaVifi_yield_and_loss_nav/`: run settings: the protocol's nav, its backing comparison and the rent index.
- `MetaVifi_yield_and_loss_order/`: run settings: one venue's gain or loss step inside a mark: which books and
  watermarks it moves.
