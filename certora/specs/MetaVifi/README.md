The core, MetaVifi: its rules by topic, and the setup they run on.

Bounds:
- Loops run at most 3 times; some runs set 1, 2, 5 or 8 instead.

Folders:
- `MetaVifi_access_and_reach/`: who may move each piece of the core's state, and which of its calls can go through.
- `MetaVifi_currency_pair/`: the core's invariants and transitions with two currencies registered, stated for each of
  the two.
- `MetaVifi_currency_pair_termination/`: the two-currency rules at the mark and termination calls.
- `MetaVifi_depth/`: what a depth removal pulls and moves, and a currency's liquid capacity.
- `MetaVifi_genesis/`: what a currency's registration takes, opens and refuses, and what an unregistered id holds.
- `MetaVifi_high_level/`: one operation end to end: the books an expansion, an exit or a hub move changes, and by how
  much.
- `MetaVifi_high_level_depth/`: a depth addition, a depth removal or a venue deployment end to end.
- `MetaVifi_high_level_expansion/`: an expansion and a mint end to end: fee, rounding, funding rate and headroom.
- `MetaVifi_high_level_float/`: draws, manager fees, hub moves and reservations against the float an unbooked loss
  leaves.
- `MetaVifi_high_level_vault/`: the vault's calls into the core: fees, payouts, a Curator's defend and the liquidity
  report.
- `MetaVifi_math/`: the protocol's own math: funding legs, genesis sums, the protocol rate and pool balances.
- `MetaVifi_math_exit/`: the size of an exit against the exact root of its equation, and what its rounding leaves.
- `MetaVifi_math_funded_rate/`: the funded rate of an expansion or a mint: its cap, its floor and its subsidy.
- `MetaVifi_otc/`: the OTC desk: what each fill books, the fee it pays, and when it fills nothing.
- `MetaVifi_otc_band/`: what the desk's band on nav can do to a fill.
- `MetaVifi_otc_round_trip/`: a forward and a reverse desk fill across a print in one block.
- `MetaVifi_raise/`: the raise: how the core meets an unbooked loss past the vault's claim.
- `MetaVifi_reverts/`: when a call of the core must fail, and when it must go through.
- `MetaVifi_reverts_redeemers_refused/`: what the core pays out while its liquidity report has the vault refuse
  redeemers.
- `MetaVifi_state/`: what holds in every reachable state of the core, and which of its states never change back.
- `MetaVifi_state_clocks/`: how a theta clock's records fit together in every reachable state.
- `MetaVifi_state_variable_transitions/`: which calls may move each of the core's books, and in which direction.
- `MetaVifi_swapmath_step/`: Uniswap v4's one-step swap pricing, on copies a script holds equal to the v4 code.
- `MetaVifi_swaps/`: what a swap collects, books and burns through the core.
- `MetaVifi_termination/`: a currency's end: what a declared or enforced termination takes and how its close moves the
  escrow.
- `MetaVifi_termination_theta/`: the theta clock: when a termination falls due, and how pauses, dips and lifts move it.
- `MetaVifi_termination_valid_state/`: the core's invariants and transitions at the mark and termination calls.
- `MetaVifi_usdc_doors/`: the core's USDC, float, fee books and tokens at the swaps, marks, terminations and
  registrations.
- `MetaVifi_venues/`: the yield venues: what a mark, a payout, a listing or a write-down does to each.
- `MetaVifi_venues_ayc/`: a venue's cap and read, and a raise that writes a loss down across venues.
- `MetaVifi_venues_payable/`: whether a payout goes through while idle USDC and what the venues can pay cover it.
- `MetaVifi_venues_silent/`: what a mark does to the watermark and freeze clock of a venue that does not answer.
- `MetaVifi_yield_and_loss/`: the yield mark: how it books a venue's gain, and the order in which a loss is met.
- `MetaVifi_yield_and_loss_nav/`: the protocol's nav, its backing comparison and the rent index.
- `MetaVifi_yield_and_loss_order/`: one venue's gain or loss step inside a mark: which books and watermarks it moves.
- `setup/`: the setup of the core's scenes: a base, and one folder of models, starting points and helpers per topic.
