The setup of the ERC-4626 adapter's scene: its venue models, premises and helpers.

Files:
- `ERC4626Adapter_base.spec`: the adapter's base: its contract alias, constants and bounds, with no venue model.
- `ERC4626Adapter_definitions.spec`: the ERC4626Adapter valid state spec's helpers.
- `ERC4626Adapter_properties_basis_ceiling_point_definitions.spec`: one ERC-4626 venue above its gain ceiling, and the
  core's pull of the whole value it counts.
- `ERC4626Adapter_properties_basis_definitions.spec`: the adapter's gross value, and a pull of at least the valuation of
  a venue with a basis.
- `ERC4626Adapter_properties_capacity_definitions.spec`: ERC-4626 on the vault's own limit for the adapter.
- `ERC4626Adapter_properties_definitions.spec`: the ERC4626Adapter properties spec's helpers.
- `ERC4626Adapter_properties_deposit_definitions.spec`: the adapter's gross value, as the deposit rules read it.
- `ERC4626Adapter_properties_supported_vault_definitions.spec`: the setup of the supported-vault properties.
- `ERC4626Adapter_properties_supported_vault_deposit_floors_definitions.spec`: the vault's two floors as free functions.
- `ERC4626Adapter_properties_sweep_definitions.spec`: a venue with no basis whose leftover shares the vault values at no
  USDC, swept by the core to itself.
- `ERC4626Adapter_properties_sweep_value_definitions.spec`: the setup of the sweep's value over a vault that keeps its
  own share accounting.
- `ERC4626Adapter_redeem_model.spec`: the vault's redeem, which the accounting model leaves out, for the sweep's conf
  alone.
- `ERC4626Adapter_redeem_plain_model.spec`: the vault's redeem for the plain venue model, which leaves it out.
- `ERC4626Adapter_solo.spec`: ERC4626Adapter with its vault and its core as models; no other scene compiles this
  adapter.
- `ERC4626Adapter_solo_accounting.spec`: ERC4626Adapter over a vault that keeps its own share accounting, and its core
  as a model.
- `ERC4626Adapter_valid_state_run_definitions.spec`: the ERC4626Adapter valid state run spec's methods entries.
