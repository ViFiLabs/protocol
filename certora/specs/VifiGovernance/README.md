The governance contract: its roles, delays and window, and its one binding of core, keeper and vault.

Bounds:
- Loops run at most 8 times.

Folders:
- `setup/`: the setup of the governance scene.

Files:
- `VifiGovernance_properties.spec`: roles and delays at deployment, the execution window, and binding the core, keeper
  and vault once.
- `VifiGovernance_properties_last_admin_point.spec`: the only Admin gives its role up after a real genesis.
- `VifiGovernance_properties_otc_prices.spec`: binding the core sets its flag and maps each of its functions, OTC prices
  included, to its role.
