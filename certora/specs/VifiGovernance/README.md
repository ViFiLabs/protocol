# The protocol's governance

The governance contract holds the protocol's roles, delays and execution window, and binds the core, the keeper and
the vault once. These rules state the roles and delays at deployment, who may act and when, and that binding maps
each bound function to its role.

- `VifiGovernance_properties.spec`: roles and delays at deployment, the execution window, and binding the core, keeper and vault once.
- `VifiGovernance_properties_last_admin.spec`: whether the only Admin's grant survives every call, so the governance keeps an Admin.
- `VifiGovernance_properties_last_admin_admitted_run.spec`: the same with ADMIN_ROLE administered by itself.
- `VifiGovernance_properties_otc_prices.spec`: binding the core sets its flag and maps each of its functions, OTC prices included, to its role.
