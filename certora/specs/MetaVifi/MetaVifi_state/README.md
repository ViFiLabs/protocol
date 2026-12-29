What holds in every reachable state of the core, and which of its states never change back.

Files:
- `MetaVifi_state_transitions.spec`: a terminated currency stays terminated at its claim rate; a spent listing exemption
  stays spent.
- `MetaVifi_state_transitions_baseline_run.spec`: runs the state transition rules in the core's scene, without the
  set-once setters.
- `MetaVifi_state_transitions_baseline_vault_views_run.spec`: runs the termination's finality, the vault's views free.
- `MetaVifi_state_transitions_mark_termination_run.spec`: a terminated currency stays terminated and keeps its locked
  claim rate, at the mark calls.
- `MetaVifi_valid_state.spec`: the core's invariants: float, escrow, tokens, pauses, theta clock, venues, exposure ramp,
  unregistered ids.
- `MetaVifi_valid_state_baseline_doors_reach.spec`: each core external function but the set-once setters returns from
  the registered state.
- `MetaVifi_valid_state_baseline_run.spec`: runs the core's invariants.
- `MetaVifi_valid_state_baseline_vault_views_run.spec`: runs seventeen of the core's invariants, the vault's views
  answered free.
- `MetaVifi_valid_state_custody_add_liquidity_run.spec`: the USDC cover at addLiquidity, from a start that holds the
  fiat the keeper sends first.
- `MetaVifi_valid_state_custody_delist_adapter_run.spec`: the USDC cover at delistAdapter, from a start whose rounding
  reserve is unspent.
- `MetaVifi_valid_state_custody_gap.spec`: how far the core's books may run past its USDC and watermarks.
- `MetaVifi_valid_state_custody_gap_baseline_run.spec`: runs the custody gap rule on the baseline setup.
- `MetaVifi_valid_state_custody_payers_run.spec`: the USDC cover at the five payers, their venues paying exactly the
  ask, in one step.
- `MetaVifi_valid_state_expansion_bracket_run.spec`: runs the invariants at the expansion, mulDiv bracketed by products.
- `MetaVifi_valid_state_ft_supply.spec`: the fiat token supply covers the PoolManager's and the parked fiat tokens.
- `MetaVifi_valid_state_ft_supply_expansion_bracket_run.spec`: runs the fiat supply invariant at an expansion, mulDiv
  bracketed by its two products.
- `MetaVifi_valid_state_parked_fiat_expansion_bracket_reach.spec`: an expansion returns from the parked fiat invariant's
  step start, mulDiv bracketed.
- `MetaVifi_valid_state_parked_fiat_vault_views_run.spec`: the parked fiat invariant, the vault's views answered free
  and without the set-once setters.
- `MetaVifi_valid_state_registry_theta_floor_run.spec`: runs a registered currency's theta floor, the deployment's floor
  held.
- `MetaVifi_valid_state_termination_vault_views_run.spec`: the five termination invariants, the vault's views answered
  free and without the set-once setters.
- `MetaVifi_valid_state_venue_gas_caps.spec`: a listed venue's gas caps stay in the compiled range, an unlisted one has
  none.
- `MetaVifi_valid_state_venue_gas_caps_run.spec`: runs the venues' six gas cap rules in the core's scene, without the
  set-once setters.
- `MetaVifi_valid_state_venue_limit.spec`: the core lists at most four venues.
- `MetaVifi_valid_state_venue_limit_run.spec`: runs the four-venue limit in the core's scene, where the list may grow to
  five.
