Run settings: the hook on a currency's FT and USDC pool, which sends each swap through the core.

Files:
- `properties.conf`: swap deltas and balances, flags, fee, pay-in, the swaps the hook can carry, its refusals and
  callers.
- `properties_wide_rules.conf`: unimplemented callbacks, the whole permission set.
- `unbound.conf`: binding the hook and opening its pool: who may, what then stays put, which openings it admits.
- `valid_state.conf`: the bound hook's invariants, the core and the PoolManager as models; `unbound.conf` runs them
  through `bind` and `beforeInitialize`.
