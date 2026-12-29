The VARQ hook run together with the core it calls: swaps by exact input or output, on both sides.

Bounds:
- Loops run at most 3 times; some runs set 1 instead.

Folders:
- `setup/`: the setup of the VARQ hook run together with the core: its base, its swap and its starting points.

Files:
- `VARQHook_LinkedMetaVifi_properties.spec`: an exact USDC input counts in whole, draws what it counts, leaves the
  hook's FT, and can go through the core.
- `VARQHook_LinkedMetaVifi_properties_contraction_exact_input.spec`: what an exact FT input counts, draws and leaves,
  and its reach.
- `VARQHook_LinkedMetaVifi_properties_contraction_exact_input_point.spec`: in one chosen state, an exact FT input counts
  in whole and can go through the core.
- `VARQHook_LinkedMetaVifi_properties_contraction_exact_input_point_draw.spec`: with FT donated, what an exact FT input
  draws, and that it can go through.
- `VARQHook_LinkedMetaVifi_properties_contraction_exact_input_point_ft_range.spec`: an exact input of 0.01 to 1,000,000
  FT counts in whole and can pass.
- `VARQHook_LinkedMetaVifi_properties_contraction_exact_output.spec`: what an exact USDC output credits, draws and
  leaves; it can go through.
- `VARQHook_LinkedMetaVifi_properties_contraction_exact_output_point.spec`: with USDC donated, what an exact USDC output
  credits and leaves.
- `VARQHook_LinkedMetaVifi_properties_contraction_exact_output_point_credit_bracket_run.spec`: runs the credit of an
  exact USDC output, mulDiv bracketed.
- `VARQHook_LinkedMetaVifi_properties_contraction_exact_output_point_draw.spec`: with FT donated, the FT an exact USDC
  output draws.
- `VARQHook_LinkedMetaVifi_properties_expansion_exact_input_door.spec`: at the entry point, what an exact USDC input
  draws and leaves.
- `VARQHook_LinkedMetaVifi_properties_expansion_exact_input_fill_point.spec`: where the OTC desk fills, an exact USDC
  input counts in whole.
- `VARQHook_LinkedMetaVifi_properties_expansion_exact_input_fill_point_reach.spec`: the desk can fill part of an exact
  USDC input through the hook.
- `VARQHook_LinkedMetaVifi_properties_expansion_exact_input_point_asserts.spec`: in one chosen state, what an exact USDC
  input draws and leaves.
- `VARQHook_LinkedMetaVifi_properties_expansion_exact_input_witness.spec`: in a second chosen state, an exact USDC input
  can go through the core.
- `VARQHook_LinkedMetaVifi_properties_expansion_exact_output.spec`: what an exact FT output credits, draws and leaves,
  and that it can go through.
- `VARQHook_LinkedMetaVifi_properties_expansion_exact_output_point.spec`: in one chosen state, an exact FT output can go
  through the core.
- `VARQHook_LinkedMetaVifi_properties_expansion_exact_output_point_asserts.spec`: with FT donated, what an exact FT
  output credits and draws.
