# Valid state and transitions

The core's valid state is a pack of invariants about every reachable state: the float and its USDC cover, each
currency's escrow and tokens, its pause and theta clock records, the venue list and the exposure ramp. The state
transition rules state that a terminated currency stays terminated at its claim rate and that a spent listing
exemption stays spent.

- `MetaVifi_valid_state.spec`: the core's invariants: float, escrow, tokens, pauses, theta clock, venues, exposure ramp, unregistered ids.
- `MetaVifi_valid_state_baseline_run.spec`: runs those invariants in the core's scene.
- `MetaVifi_valid_state_baseline_vault_views_run.spec`: seventeen of them, the vault's views answered free and the set-once setters out.
- `MetaVifi_valid_state_expansion_bracket_run.spec`: the float, token and termination invariants and the unregistered ids at the expansion, mulDiv bracketed by its two products.
- `MetaVifi_valid_state_termination_vault_views_run.spec`: the five termination invariants, the vault's views answered free and the set-once setters out.
- `MetaVifi_valid_state_parked_fiat_vault_views_run.spec`: the parked fiat invariant, the vault's views answered free and the set-once setters out.
- `MetaVifi_valid_state_ft_supply.spec`: the fiat token supply covers the PoolManager's fiat tokens and the parked fiat, so circulating fiat is never negative.
- `MetaVifi_valid_state_ft_supply_expansion_bracket_run.spec`: the same at the expansion, mulDiv bracketed by its two products.
- `MetaVifi_valid_state_registry_theta_floor_run.spec`: a registered currency's theta floor stays nonzero, with the deployment's positive floor held.
- `MetaVifi_state_transitions.spec`: a terminated currency stays terminated at its claim rate; a spent listing exemption stays spent.
- `MetaVifi_state_transitions_baseline_run.spec`: runs those two rules in the core's scene.
- `MetaVifi_state_transitions_mark_termination_run.spec`: the termination rule at the mark calls.
