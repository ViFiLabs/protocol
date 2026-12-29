Run settings: the size of an exit against the exact root of its equation, and what its rounding leaves.

Files:
- `exitmath_capacity_point_lemma.conf`: the real optimalR at the genesis capacity point and one RT on.
- `exitmath_capacity_purchase_point_lemma.conf`: the real optimalR for all circulating fiat, before and after a
  purchase.
- `exitmath_expansion_point_lemma.conf`: the real optimalR at the genesis point before and after a parity expansion.
- `exitmath_genesis_exit_point_lemma.conf`: the real optimalR at the genesis books, all circulating fiat out.
- `exitmath_point_lemma.conf`: the real optimalR at the contraction point.
- `exitmath_price_lift_point_lemma.conf`: the real optimalR for 1,000,000 fiat tokens after a price lift.
- `exitmath_print_pool_lemmas.conf`: the real optimalR at the print point's pool, its root bracket and its monotonicity.
- `exitmath_print_pool_lemmas_high_fiat.conf`: optimalR's root bracket at the print pool, fiat from 2 to the power 146
  at 1e18 scale.
- `exitmath_print_pool_lemmas_low_fiat.conf`: optimalR's root bracket at the print pool, fiat below 2 to the power 146
  at 1e18 scale.
- `exitmath_root_agreement.conf`: what the two exit roots do on overflow and below it.
- `exitmath_round_trip_fall_point_lemma.conf`: the real optimalR for the fiat a 50,500 USDC purchase buys after a rate
  fall.
- `exitmath_round_trip_point_lemma.conf`: the real optimalR for the fiat a 1,000 USDC purchase buys after a rate rise.
- `exitmath_shift_up_ceil.conf`: the rounded-up shift on the patched copy, precise bitwise operations.
- `exitmath_spot_claim_lemma.conf`: the real optimalR never sizes an exit above its fiat's spot claim.
- `math_slice_exit_dust.conf`: an exit falls short of the most it can afford by at most its root's rounding.
- `math_slice_exit_dust_cut.conf`: a cut exit falls short of what it affords by its rounding and one raw USDC unit.
- `math_slice_exit_dust_cut_bracket.conf`: a cut exit's shortfall, the root, mulDiv and the slice's divisions bracketed.
- `math_slice_exit_dust_cut_real_rate.conf`: a cut exit at a real rate can park what a million more RT wei cost.
- `math_slice_exit_root_exact_answers.conf`: the exit root's rule with each division, root and rounded-up shift
  bracketed.
- `math_slice_exit_split.conf`: two exits back to back redeem no more than the exit of their sum.
- `math_slice_exit_split_cut.conf`: two exits cut to whole raw USDC units, back to back, redeem no more than the exit of
  their sum.
- `math_slice_exit_split_cut_bracket.conf`: two cut exits against one, the root, mulDiv and the slice's divisions
  bracketed.
- `math_slice_net_width_light.conf`: the exact-output net at the admitted widths, its widths by lemmas.
- `math_slice_root_width.conf`: the exit root and the exact-output net, real amounts at any 128-bit rate.
- `math_slice_root_width_bracket.conf`: the exit root and the exact-output net, divisions, roots, logs and shifts
  bracketed.
- `math_slice_root_width_exit_light.conf`: the exit root at the admitted widths, its shift by a lemma.
- `math_slice_root_width_free_answers.conf`: the exit root at the admitted widths, square roots and mulDiv quotients
  answered freely.
- `math_slice_root_width_shifted.conf`: the exit root at the admitted widths with the terms shifted, roots and quotients
  free.
- `math_slice_root_width_unshifted.conf`: the exit root at the admitted widths with no term shifted, roots and quotients
  free.
