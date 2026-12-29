The hook on a currency's FT and USDC pool, which sends each swap through the core.

Bounds:
- Loops run at most 3 times.

Folders:
- `setup/`: the setup of the VARQ hook's scene.

Files:
- `VARQHook_properties.spec`: swap deltas and balances, flags, fee, pay-in, the swaps the hook can carry, its refusals
  and callers.
- `VARQHook_properties_wide_rules.spec`: unimplemented callbacks fail, exactly four flags are set, and the hook can
  answer its permission set.
- `VARQHook_unbound.spec`: binding the hook and opening its pool: who may, what then stays put, which openings it
  admits.
- `VARQHook_valid_state.spec`: the hook's pool key charges no fee, names this hook and trades USDC on one leg.
- `VARQHook_valid_state_run.spec`: runs the VARQ hook's invariants over the core stub and the PoolManager model.
