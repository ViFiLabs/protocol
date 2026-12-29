The setup of the governance scene.

Files:
- `VifiGovernance_base.spec`: the governance scene's base: the contract with OpenZeppelin's AccessManager as code.
- `VifiGovernance_definitions.spec`: the governance properties spec's helpers.
- `VifiGovernance_last_admin_point_definitions.spec`: the end of genesis, where the deploy key hands ADMIN_ROLE to the
  Admin.
- `VifiGovernance_properties_last_admin_definitions.spec`: the mirror of the ADMIN_ROLE grants and its definitions, read
  by the last Admin's spec.
