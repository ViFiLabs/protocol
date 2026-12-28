The setup of the vpAMM hook's scene.

Files:
- `vpAMMHook_base.spec`: the hook's base: its contract alias, constants and bounds.
- `vpAMMHook_properties_definitions.spec`: the vpAMMHook properties spec's helpers.
- `vpAMMHook_properties_wide_rules_definitions.spec`: the groups of functions the vpAMM hook's rules over every function
  name.
- `vpAMMHook_solo.spec`: the core as a model for the solo scene; a scene compiling the real core beside this hook never
  imports this file.
