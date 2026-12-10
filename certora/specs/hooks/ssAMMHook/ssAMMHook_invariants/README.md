# The hook's invariants and transitions

These rules state the hook's valid state: share sums, reserves, claims, locks and binding stay consistent.
Transition rules state which calls move each book, and the wide rules and the unbound pool what stays
fixed around them.

- `ssAMMHook_valid_state.spec`: share sums, locked minimum, reserves, claims, locks, scales, binding and amplification stay consistent.
- `ssAMMHook_valid_state_run.spec`: runs those invariants over the core and PoolManager models.
- `ssAMMHook_state_transitions.spec`: which calls move the reserves against the share supply, and when pending and active shares move.
- `ssAMMHook_variable_transitions.spec`: when commitment locks, banked rent, the PoolManager delta and excess claims may move.
- `ssAMMHook_variable_transitions_pending_width.spec`: whether an owner's pending row stays payable through the signed payout.
- `ssAMMHook_variable_transitions_pending_width_admitted_run.spec`: that it stays within the signed payout's width, the hook as written and the book's D line.
- `ssAMMHook_wide_rules.spec`: unimplemented callbacks fail, exactly five flags are set, only the core gets through core-only entries.
- `ssAMMHook_two_run_sweep.spec`: sweeps from one saved state: a donation moves only the payout, a replay pays the same, both can complete.
- `ssAMMHook_unbound.spec`: opening the pool and binding the hook: who may, which openings fail, what stays frozen after.
- `ssAMMHook_unbound_opener.spec`: whether the pool admits one opener only, one of two distinct senders from one state being refused.
- `ssAMMHook_unbound_opener_admitted_run.spec`: that the pool admits one opener only, the hook as its writers leave it.
