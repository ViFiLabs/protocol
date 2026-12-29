The setup of the VARQ hook's scene.

Files:
- `VARQHook_base.spec`: the hook's base: its contract alias, constants and bounds.
- `VARQHook_cvl.spec`: the VARQ hook as the core reads it at registration, for a scene that compiles no VARQHook.
- `VARQHook_definitions.spec`: the VARQHook valid state spec's helpers.
- `VARQHook_properties_definitions.spec`: the VARQHook properties spec's definitions and helpers.
- `VARQHook_properties_wide_rules_definitions.spec`: the groups of functions the VARQ hook's rules over every function
  name.
- `VARQHook_solo.spec`: the core as its Solidity stub and the PoolManager as a model, for the solo scene.
- `VARQHook_unbound_definitions.spec`: the VARQHook unbound spec's definitions.
