The adapter that puts the protocol's idle USDC into an ERC-4626 vault and takes it back.

Bounds:
- Loops run at most 3 times.

Folders:
- `setup/`: the setup of the ERC-4626 adapter's scene: its venue models, premises and helpers.

Files:
- `ERC4626Adapter_issue_restatements.spec`: the shares left after a pull of the whole valuation.
- `ERC4626Adapter_issue_restatements_pull_floors_run.spec`: the pull of a venue's valuation on what arithmetic gives of
  the vault's floors.
- `ERC4626Adapter_properties.spec`: price time, withdraw limit, capped value, and the rules every adapter keeps.
- `ERC4626Adapter_properties_accounting.spec`: an exact withdrawal consumes at most the USDC it pays plus two raw units,
  and can consume more than one above it.
- `ERC4626Adapter_properties_accounting_two_units_supported.spec`: from a supported vault, an exact withdrawal can
  consume two raw units above the USDC it pays.
- `ERC4626Adapter_properties_basis_ceiling_point.spec`: a full pull of an ERC-4626 venue over its gain ceiling, from one
  start.
- `ERC4626Adapter_properties_capacity.spec`: the core can withdraw the vault's reported limit through the adapter.
- `ERC4626Adapter_properties_deposit.spec`: whether a deposit can raise its shares' value by less than its USDC less one
  raw unit.
- `ERC4626Adapter_properties_deposit_two_units.spec`: a deposit raises its shares' value by at least its USDC less two
  raw units, and can fall two units short.
- `ERC4626Adapter_properties_supported_vault.spec`: what fails a deposit into a supported vault; the core can withdraw
  its reported limit.
- `ERC4626Adapter_properties_supported_vault_deposit_bracket_run.spec`: runs the supported vault's deposit refusals with
  the vault's divisions bracketed.
- `ERC4626Adapter_properties_supported_vault_deposit_floors_run.spec`: runs the supported vault's deposit rule on two
  facts of arithmetic.
- `ERC4626Adapter_properties_sweep.spec`: with no basis and leftover shares the vault values at no USDC, a sweep goes
  through and can leave them in the adapter.
- `ERC4626Adapter_properties_sweep_basis.spec`: a sweep of a venue that still carries a basis is refused, and the core's
  sweep can be refused.
- `ERC4626Adapter_properties_sweep_value.spec`: a sweep of a venue with no basis can pay the core a value above zero.
- `ERC4626Adapter_valid_state.spec`: the vault takes the adapter's USDC as its asset; the core and USDC addresses are
  never zero.
- `ERC4626Adapter_valid_state_run.spec`: runs the adapter's invariants, with the vault and the core as models.
