Run settings: the adapter that puts the protocol's idle USDC into an ERC-4626 vault and takes it back.

Files:
- `issue_restatements.conf`: a pull of the valuation against the shares' value above it.
- `issue_restatements_pull_floors.conf`: a pull of the valuation against the value above it, on one fact about the
  floors.
- `properties.conf`: price time, withdraw limit, capped value, and the rules every adapter keeps.
- `properties_accounting.conf`: an exact withdrawal consumes at most the USDC it pays plus two raw units, and can
  consume more than one above it.
- `properties_accounting_two_units_supported.conf`: from a supported vault, an exact withdrawal can consume two raw
  units above the USDC it pays.
- `properties_basis_ceiling_point.conf`: a full pull of a venue above its gain ceiling from one start.
- `properties_capacity.conf`: the core's withdrawal of the limit the vault reports.
- `properties_deposit.conf`: whether a deposit can raise its shares' value by less than its USDC less one raw unit.
- `properties_deposit_two_units.conf`: a deposit raises its shares' value by at least its USDC less two raw units, and
  can fall two units short.
- `properties_supported_vault.conf`: what fails a deposit into a supported vault, and the core's withdrawal of its
  limit.
- `properties_supported_vault_deposit_bracket.conf`: deposit refusals over a supported vault, the vault's divisions
  bracketed.
- `properties_supported_vault_deposit_floors.conf`: deposit refusals over a supported vault, on one fact about the
  vault's floors.
- `properties_sweep.conf`: a sweep with no basis and leftover shares worth no USDC: whether it goes through, and what it
  leaves.
- `properties_sweep_basis.conf`: a sweep of a venue that still carries a basis is refused, and the core's sweep can be
  refused.
- `properties_sweep_value.conf`: a sweep of a venue with no basis can pay the core a value above zero.
- `valid_state.conf`: the adapter's invariants, with the vault and the core as models.
