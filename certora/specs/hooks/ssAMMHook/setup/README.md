The setup of the stable pool hook's scene: its storage, its curve and its starting points.

Files:
- `ssAMMHook_admitted_start_definitions.spec`: the ssAMM hook's binding, pool key and pool book as its writers leave
  them, for every admitted run with the hook.
- `ssAMMHook_base.spec`: the hook's base: its contract alias, constants and bounds.
- `ssAMMHook_cvl.spec`: the ssAMM hook as the core reaches it, for a scene that compiles no ssAMMHook; one book per hook
  address.
- `ssAMMHook_definitions.spec`: the ssAMMHook valid state spec's definitions and helpers.
- `ssAMMHook_high_level_definitions.spec`: the ssAMMHook high level spec's helpers.
- `ssAMMHook_high_level_refused_leg_doors_definitions.spec`: the hook's entries that try to pay a leg and keep it in
  escrow when the token refuses.
- `ssAMMHook_high_level_refusing_fiat_definitions.spec`: whether a token refuses every move to an account.
- `ssAMMHook_high_level_swap_rounding_definitions.spec`: the curve's own amount for a swap, before any rounding.
- `ssAMMHook_pending_width_point_definitions.spec`: the peso pool after two equal deposits by one Guarantor, who asks
  for every share back.
- `ssAMMHook_reachability_definitions.spec`: the ssAMMHook reachability spec's helpers.
- `ssAMMHook_rent_book_admitted_definitions.spec`: an owner's unpaid rent within USDC's supply.
- `ssAMMHook_solo.spec`: the core and the PoolManager as models, for the solo scene.
- `ssAMMHook_stableswap_slice_definitions.spec`: the ssAMMHook stableswap slice spec's methods entries, definitions and
  helpers.
- `ssAMMHook_storage.spec`: mirrors of the hook's storage, slot by slot.
- `ssAMMHook_two_run_definitions.spec`: saved copies of every persistent ghost this scene's CVL writes, put back between
  two runs from one saved state.
- `ssAMMHook_unbound_definitions.spec`: the ssAMMHook unbound spec's definitions.
- `ssAMMHook_unbound_opener_definitions.spec`: a key v4's PoolManager can hand this hook.
- `ssAMMHook_wide_rules_definitions.spec`: the groups of functions the ssAMM hook's rules over every function name.
