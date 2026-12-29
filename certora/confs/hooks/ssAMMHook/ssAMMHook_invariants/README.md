Run settings: what always holds in the stable pool's books, and which calls move each of them.

Files:
- `state_transitions_callbacks_out.conf`: runs ten state rules, the refusing callbacks left out.
- `two_run_sweep.conf`: sweeps from one saved state: a donation moves only the payout, a replay pays the same, both can
  complete.
- `unbound.conf`: opening the pool and binding the hook: who may, and what fails.
- `unbound_callbacks_out.conf`: eleven rules on opening the pool, without the pool's eight callbacks that always refuse.
- `unbound_opener.conf`: whether the pool admits one opener only, one of two distinct senders from one state being
  refused.
- `unbound_opener_admitted.conf`: that the pool admits one opener only, the hook as its writers leave it.
- `unbound_wide_leg_refusal.conf`: opening the pool refuses a token of more than 18 decimals.
- `valid_state.conf`: runs the two escrow sums over the core and PoolManager models, without the ten functions a bound
  hook always refuses.
- `valid_state_amplification_callbacks_out.conf`: runs the amplification invariant, the refusing callbacks left out.
- `valid_state_callbacks_out.conf`: runs fourteen hook invariants, the refusing callbacks left out.
- `valid_state_refusing_leg.conf`: the four escrow invariants, over tokens that may refuse a transfer.
- `variable_transitions_callbacks_out.conf`: runs seven variable rules, the refusing callbacks left out.
- `variable_transitions_pending_width_point.conf`: from one real start, a full withdrawal request, and whether a payout
  can pay it.
- `wide_rules.conf`: unimplemented callbacks fail, exactly five flags are set, only the core gets through core-only
  entries.
