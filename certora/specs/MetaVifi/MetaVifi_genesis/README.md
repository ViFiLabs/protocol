What a currency's registration takes, opens and refuses, and what an unregistered id holds.

Files:
- `MetaVifi_currency_genesis_books_clear.spec`: a registration opens clear books, funds itself from the float and books
  at most what is paid in.
- `MetaVifi_currency_genesis_deployable_bound.spec`: a registration that commits more than the deployable float is
  refused.
- `MetaVifi_currency_genesis_reachability.spec`: the protocol can register a currency on the free id.
- `MetaVifi_currency_genesis_registration_frame.spec`: what a currency registration leaves alone.
- `MetaVifi_currency_genesis_registry_list_vault_views_run.spec`: the registry list rule, the vault's views answered
  free and without the set-once setters.
- `MetaVifi_currency_genesis_theta_floor_vault_views_run.spec`: the positive theta floor invariant, the vault's views
  answered free.
- `MetaVifi_currency_genesis_valid_state.spec`: the registry lists each registered currency once, with its theta floor;
  unregistered ids carry no state.
- `MetaVifi_currency_genesis_valid_state_expansion_bracket_run.spec`: runs the genesis invariants at an expansion,
  mulDiv bracketed by its two products.
- `MetaVifi_currency_genesis_valid_state_run.spec`: runs the genesis invariants in their scene, without the set-once
  setters.
- `MetaVifi_currency_genesis_valid_state_vault_views_run.spec`: runs fifteen genesis invariants, the vault's views
  answered free, without the set-once setters.
- `MetaVifi_currency_genesis_variable_transitions.spec`: only their setters move a currency's terms; no call rewrites
  the registry.
- `MetaVifi_currency_genesis_variable_transitions_run.spec`: runs the registered terms rules in the genesis scene,
  without the set-once setters.
- `MetaVifi_currency_genesis_variable_transitions_vault_views_run.spec`: runs the registered terms rules with the
  vault's views free and no set-once setter.
- `MetaVifi_currency_genesis_wiring_frame.spec`: a registration moves no vault, factory or keeper address.
