The setup of the VARQ hook run together with the core: its base, its swap and its starting points.

Files:
- `VARQHook_LinkedMetaVifi_base.spec`: the scene's base: the core and the VARQ hook as code, their other neighbours as
  models.
- `VARQHook_LinkedMetaVifi_contraction.spec`: the contraction scene: every rule importing this layer swaps FT in, so the
  hook never calls the core's expansion.
- `VARQHook_LinkedMetaVifi_contraction_point.spec`: the starting point of a swap of one FT in or one USDC out.
- `VARQHook_LinkedMetaVifi_deployment_bounds.spec`: a registration's configuration at what each writer admits, for the
  point witnesses.
- `VARQHook_LinkedMetaVifi_expansion.spec`: the expansion scene: every rule importing this layer swaps USDC in, so the
  hook never calls the core's contraction.
- `VARQHook_LinkedMetaVifi_expansion_exact_in_fill_point.spec`: one exact USDC input whose start has the OTC desk fill
  it.
- `VARQHook_LinkedMetaVifi_expansion_exact_in_point.spec`: one exact USDC input from the exact output point's books.
- `VARQHook_LinkedMetaVifi_expansion_point.spec`: one exact FT output with the config's fee, at a rate just past its
  staleness window.
- `VARQHook_LinkedMetaVifi_properties_contraction_exact_input_point_draw_definitions.spec`: the point's further values
  with one FT donated to the core.
- `VARQHook_LinkedMetaVifi_properties_contraction_exact_input_point_ft_range_definitions.spec`: the QM contraction
  point's exact FT input over an FT range.
- `VARQHook_LinkedMetaVifi_properties_contraction_exact_output_point_credit_bracket_run_definitions.spec`: the venue
  answer of the credit run.
- `VARQHook_LinkedMetaVifi_properties_contraction_exact_output_point_definitions.spec`: the point's further values with
  USDC donated to the core.
- `VARQHook_LinkedMetaVifi_properties_contraction_exact_output_point_draw_definitions.spec`: the draw point's values,
  with 1,400 FT donated.
- `VARQHook_LinkedMetaVifi_properties_expansion_exact_input_fill_point_reach_definitions.spec`: one swap at the desk's
  fill point, every value it reads fixed.
- `VARQHook_LinkedMetaVifi_properties_expansion_exact_input_fill_point_reach_divisions_definitions.spec`: the reach's
  divisions, as a table.
- `VARQHook_LinkedMetaVifi_properties_expansion_exact_input_witness_definitions.spec`: the witness's state beyond the
  point's pins.
- `VARQHook_LinkedMetaVifi_properties_expansion_exact_output_point_asserts_definitions.spec`: the exact-out point with
  one FT minted and donated to the core.
- `VARQHook_LinkedMetaVifi_swap.spec`: a swap the PoolManager forwards to the VARQ hook, on the pool the factory opened.
