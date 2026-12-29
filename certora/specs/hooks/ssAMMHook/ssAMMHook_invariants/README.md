What always holds in the stable pool's books, and which calls move each of them.

Which functions run:
- Functions of the hook that refuse every call are left out here; the calls folder states each refusal.

Files:
- `ssAMMHook_state_transitions.spec`: which calls move the reserves against the share supply, and when pending and
  active shares move.
- `ssAMMHook_state_transitions_callbacks_out_run.spec`: runs ten state rules, the refusing callbacks left out.
- `ssAMMHook_two_run_sweep.spec`: sweeps from one saved state: a donation moves only the payout, a replay pays the same,
  both can complete.
- `ssAMMHook_unbound.spec`: opening the pool and binding the hook: who may, which openings fail, what stays frozen
  after.
- `ssAMMHook_unbound_callbacks_out_run.spec`: runs eleven rules on opening the pool, without the pool's eight callbacks
  that always refuse.
- `ssAMMHook_unbound_opener.spec`: whether the pool admits one opener only, one of two distinct senders from one state
  being refused.
- `ssAMMHook_unbound_opener_admitted_run.spec`: that the pool admits one opener only, the hook as its writers leave it.
- `ssAMMHook_valid_state.spec`: share and escrow sums, locked minimum, reserves, claims, locks, scales, binding and
  amplification stay consistent.
- `ssAMMHook_valid_state_amplification_callbacks_out_run.spec`: runs the amplification invariant, the refusing callbacks
  left out.
- `ssAMMHook_valid_state_callbacks_out_run.spec`: runs fourteen hook invariants, the refusing callbacks left out.
- `ssAMMHook_valid_state_refusing_leg_run.spec`: runs the four hook invariants that read an escrow, on tokens that may
  refuse.
- `ssAMMHook_valid_state_run.spec`: runs the two escrow sums over the core and PoolManager models, without the ten
  functions a bound hook always refuses.
- `ssAMMHook_variable_transitions.spec`: when commitment locks, banked rent, the PoolManager delta and excess claims may
  move.
- `ssAMMHook_variable_transitions_callbacks_out_run.spec`: runs seven variable rules, the refusing callbacks left out.
- `ssAMMHook_variable_transitions_pending_width_point.spec`: one Guarantor asks to withdraw every share of a pool they
  nearly own.
- `ssAMMHook_wide_rules.spec`: unimplemented callbacks fail, exactly five flags are set, only the core gets through
  core-only entries.
