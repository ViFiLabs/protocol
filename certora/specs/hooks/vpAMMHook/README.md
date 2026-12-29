The hook that guards a currency's FT and RT pool: what it admits from the core alone, and what it refuses.

Bounds:
- Loops run at most 3 times.

Folders:
- `setup/`: the setup of the vpAMM hook's scene.

Files:
- `vpAMMHook_properties.spec`: flags, answers, no deltas or fee, what the hook admits only from the core, its refusals
  and callers.
- `vpAMMHook_properties_wide_rules.spec`: unimplemented callbacks fail, exactly four flags are set, and the hook can
  answer its permission set.
