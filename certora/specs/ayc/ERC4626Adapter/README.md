# The ERC-4626 venue adapter

ERC4626Adapter puts the protocol's idle USDC into an ERC-4626 vault and takes it back on the core's call. These rules
state how deposits, withdrawals and sweeps move its cost basis and USDC, how it values its shares, what an exact
withdrawal or a deposit costs in raw units, and which calls it refuses.

- `ERC4626Adapter_valid_state.spec`: the vault takes the adapter's USDC as its asset; the core and USDC addresses are never zero.
- `ERC4626Adapter_valid_state_run.spec`: runs those invariants, the vault and the core as models.
- `ERC4626Adapter_properties.spec`: price time, withdraw limit, capped value, deposit refusals, and the rules every adapter keeps.
- `ERC4626Adapter_properties_accounting.spec`: whether an exact withdrawal consumes at most its USDC plus one raw unit, or can consume more.
- `ERC4626Adapter_properties_accounting_two_units.spec`: an exact withdrawal consumes at most the USDC it pays plus two raw units.
- `ERC4626Adapter_properties_accounting_two_units_supported.spec`: from a supported vault, an exact withdrawal can consume two raw units above the USDC it pays.
- `ERC4626Adapter_properties_basis.spec`: whether a pull of at least the value that zeroes the basis leaves the shares worthless, or can leave them value.
- `ERC4626Adapter_properties_capacity.spec`: the core can withdraw the vault's reported limit through the adapter.
- `ERC4626Adapter_properties_supported_vault.spec`: only a stranger, an overflow or a refusing vault fails a funded deposit into a supported vault, and the core can withdraw its reported limit.
- `ERC4626Adapter_properties_supported_vault_deposit_bracket_run.spec`: runs that deposit rule with the vault's divisions bracketed by products, the same integers.
- `ERC4626Adapter_properties_deposit.spec`: whether a deposit raises its shares' value by at least its USDC less one raw unit, or can add less.
- `ERC4626Adapter_properties_deposit_two_units.spec`: a deposit raises its shares' value by at least its USDC less two raw units, and can fall two units short.
- `ERC4626Adapter_properties_sweep.spec`: whether, with no basis and leftover shares that redeem for no USDC, a sweep goes through, and that it can complete.
- `ERC4626Adapter_properties_sweep_basis.spec`: a sweep of a venue that still carries a basis is refused, and the core's sweep can be refused.
- `ERC4626Adapter_properties_sweep_value.spec`: a sweep of a venue with no basis can pay the core a value above zero.
