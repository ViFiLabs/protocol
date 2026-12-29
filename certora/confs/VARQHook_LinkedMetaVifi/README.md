Run settings: the VARQ hook run together with the core it calls: swaps by exact input or output, on both sides.

Files:
- `properties.conf`: the exact input expansion through the hook.
- `properties_contraction_exact_input.conf`: the exact input contraction through the hook.
- `properties_contraction_exact_input_point_draw_loop1.conf`: with FT donated, what an exact FT input draws, and that it
  can go through.
- `properties_contraction_exact_input_point_ft_range_loop1.conf`: an exact input of 0.01 to 1,000,000 FT, shown also at
  one FT, loops run once.
- `properties_contraction_exact_input_point_ft_range_pinned_loop1.conf`: the FT range reach pinned at one FT, loops run
  once.
- `properties_contraction_exact_input_point_loop1.conf`: in one chosen state, an exact FT input counts in whole and can
  go through the core.
- `properties_contraction_exact_output.conf`: the exact output contraction through the hook.
- `properties_contraction_exact_output_point_credit_bracket_loop1.conf`: from one start, what an exact USDC output
  credits, mulDiv bracketed, loops run once.
- `properties_contraction_exact_output_point_credit_loop1.conf`: from one start, what an exact USDC output credits,
  loops run once.
- `properties_contraction_exact_output_point_draw_loop1.conf`: with FT donated, the FT an exact USDC output draws.
- `properties_contraction_exact_output_point_loop1.conf`: from one start, what an exact USDC output leaves and that it
  can pass, loops run once.
- `properties_expansion_exact_input_door_loop1.conf`: what an exact USDC input draws and leaves, at the hook's entry,
  loops run once.
- `properties_expansion_exact_input_fill_point_loop1.conf`: what an exact USDC input books where the desk fills it,
  mulDiv bracketed, loops run once.
- `properties_expansion_exact_input_fill_point_reach_loop1.conf`: one swap the desk fills in part, every value fixed,
  loops run once.
- `properties_expansion_exact_input_point_asserts_loop1.conf`: from one start, what an exact USDC input draws and
  leaves, loops run once.
- `properties_expansion_exact_input_point_loop1.conf`: from one start, an exact USDC input that goes through the core,
  loops run once.
- `properties_expansion_exact_input_witness_loop1.conf`: from a second start, an exact USDC input that goes through the
  core, loops run once.
- `properties_expansion_exact_output.conf`: the exact output expansion through the hook.
- `properties_expansion_exact_output_point_asserts_loop1.conf`: with FT donated, what an exact FT output credits and
  draws, loops run once.
- `properties_expansion_exact_output_point_loop1.conf`: from one start, an exact FT output that goes through the core,
  loops run once.
