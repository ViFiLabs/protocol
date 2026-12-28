Run settings: what a currency's registration takes, opens and refuses, and what an unregistered id holds.

Files:
- `currency_genesis_books_clear.conf`: a registration opens with its books clear and the buffer in escrow.
- `currency_genesis_books_paid_in.conf`: the registration's books against the USDC paid in.
- `currency_genesis_deployable_bound.conf`: a registration past the deployable float is refused.
- `currency_genesis_float_debit.conf`: the registration's float debit.
- `currency_genesis_reachability.conf`: the protocol can register a currency on the free id.
- `currency_genesis_registration_frame.conf`: what a registration leaves alone.
- `currency_genesis_registry_list_vault_views.conf`: the genesis scene's registry list, the vault's views answered free,
  without the set-once setters.
- `currency_genesis_valid_state.conf`: the genesis scene's invariants, without the set-once setters.
- `currency_genesis_valid_state_contraction.conf`: the genesis scene's invariants at a contraction.
- `currency_genesis_valid_state_contraction_theta_floors.conf`: the two theta floor invariants at a contraction.
- `currency_genesis_valid_state_expansion.conf`: the genesis scene's invariants at an expansion.
- `currency_genesis_valid_state_expansion_bracket.conf`: the OTC limit at an expansion, mulDiv bracketed by products.
- `currency_genesis_valid_state_expansion_bracket_others.conf`: the other fifteen invariants at an expansion, mulDiv
  bracketed.
- `currency_genesis_valid_state_theta_floor_vault_views.conf`: the positive theta floor, the vault's views answered
  free.
- `currency_genesis_valid_state_vault_views.conf`: the genesis scene's valid state, the vault's views answered free,
  without the set-once setters.
- `currency_genesis_variable_transitions.conf`: the registered terms rules in the genesis scene, without the set-once
  setters.
- `currency_genesis_variable_transitions_vault_views.conf`: the registered terms rules with the vault's views free and
  no set-once setter.
- `currency_genesis_wiring_frame.conf`: a registration moves no vault, factory or keeper.
