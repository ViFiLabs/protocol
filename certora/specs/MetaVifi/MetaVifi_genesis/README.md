# Registering a currency

These rules follow a currency registration: what it takes from the float, what the new currency's books open with,
and when it is refused. With a second registration included, invariants and transition rules state that an id still
to be registered carries no state and that a registered currency keeps its terms.

- `MetaVifi_currency_genesis_books_clear.spec`: a registration opens with empty fee books, no lock and no close, the buffer in its escrow.
- `MetaVifi_currency_genesis_books_paid_in.spec`: a registration raises the float and the new books by at most the USDC paid in for it.
- `MetaVifi_currency_genesis_deployable_bound.spec`: a registration that commits more than the deployable float is refused.
- `MetaVifi_currency_genesis_float_debit.spec`: a registration takes from the float its mint draw and buffer, less the Issuer's stake.
- `MetaVifi_currency_genesis_reachability.spec`: the protocol can register a currency on the free id.
- `MetaVifi_currency_genesis_wiring_frame.spec`: a registration moves no vault, factory or keeper address.
- `MetaVifi_currency_genesis_valid_state.spec`: the registry lists each registered currency once, with its theta floor; unregistered ids carry no state.
- `MetaVifi_currency_genesis_valid_state_run.spec`: runs those invariants in the genesis scene.
- `MetaVifi_currency_genesis_variable_transitions.spec`: no call changes a registered currency's terms; the registry never shortens or rewrites an id.
- `MetaVifi_currency_genesis_variable_transitions_run.spec`: runs those two rules in the genesis scene.
