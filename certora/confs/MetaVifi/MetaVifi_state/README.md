Run settings: what holds in every reachable state of the core, and which of its states never change back.

Files:
- `state_transitions.conf`: which states never change back, in the core's scene, without the set-once setters.
- `state_transitions_vault_views.conf`: a termination is final, the vault's views answered free, without the set-once
  setters.
- `valid_state_baseline_doors_reach.conf`: each core function but the set-once setters returns from the registered
  state.
- `valid_state_ft_supply.conf`: the fiat supply over the PoolManager's and the parked fiat.
- `valid_state_ft_supply_contraction.conf`: the fiat supply over the PoolManager's and the parked fiat, at a
  contraction.
- `valid_state_ft_supply_expansion_bracket.conf`: the fiat supply at an expansion, mulDiv bracketed by products.
- `valid_state_ft_supply_expansion_one_iteration.conf`: the fiat supply at an expansion, loops run once.
- `valid_state_parked_fiat_vault_views.conf`: the parked fiat invariant, the vault's views answered free, without the
  set-once setters.
- `valid_state_registry.conf`: the registry and settings invariants.
- `valid_state_registry_contraction.conf`: the registry and settings invariants, at a contraction.
- `valid_state_registry_contraction_par_theta_floor.conf`: max rate at least par, at a contraction.
- `valid_state_registry_expansion.conf`: the registry and settings invariants, at an expansion.
- `valid_state_registry_expansion_one_iteration.conf`: the registry and settings invariants, at an expansion, loops run
  once.
- `valid_state_registry_expansion_one_iteration_par_theta_floor.conf`: max rate at least par, at an expansion, loops run
  once.
- `valid_state_registry_expansion_par_theta_floor.conf`: max rate at least par, at an expansion.
- `valid_state_registry_par_theta_floor.conf`: max rate at least par.
- `valid_state_registry_settings_contraction.conf`: the registry and settings invariants, MV-VS-110 to 112 at a
  contraction.
- `valid_state_registry_settings_expansion.conf`: the registry and settings invariants, MV-VS-110 to 112 at an
  expansion.
- `valid_state_registry_theta_floor.conf`: a registered currency's theta floor with the deployment's floor held.
- `valid_state_registry_vault_views.conf`: the registry invariants, the vault's views answered free, without the
  set-once setters.
- `valid_state_termination.conf`: the termination invariants.
- `valid_state_termination_contraction.conf`: the termination invariants, at a contraction.
- `valid_state_termination_expansion.conf`: the termination invariants, at an expansion.
- `valid_state_termination_expansion_bracket.conf`: the termination invariants at an expansion, mulDiv bracketed by
  products.
- `valid_state_termination_vault_views.conf`: the termination invariants, the vault's views answered free, without the
  set-once setters.
- `valid_state_venue_gas_caps.conf`: the listed venues' gas caps.
- `valid_state_venue_limit.conf`: at most four venues at every other function.
- `valid_state_venue_limit_contraction.conf`: at most four venues at the contraction.
- `valid_state_venue_limit_expansion.conf`: at most four venues at the expansion.
- `valid_state_venue_limit_listing.conf`: at most four venues at the listing and the two delistings, loop bound 5.
- `valid_state_venues.conf`: the venues invariants.
- `valid_state_venues_contraction.conf`: the venues invariants, at a contraction.
- `valid_state_venues_expansion.conf`: the venues invariants, at an expansion.
