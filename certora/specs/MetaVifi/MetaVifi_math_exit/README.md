The size of an exit against the exact root of its equation, and what its rounding leaves.

Files:
- `MetaVifi_exitmath_capacity_point_lemma.spec`: ExitMath's real optimalR at the genesis capacity point, at rest and one
  RT on.
- `MetaVifi_exitmath_capacity_purchase_point_lemma.spec`: ExitMath's real optimalR for all circulating fiat, before and
  after one purchase.
- `MetaVifi_exitmath_expansion_point_lemma.spec`: ExitMath at one genesis point, before and after a parity expansion.
- `MetaVifi_exitmath_genesis_exit_point_lemma.spec`: ExitMath's real optimalR for all the fiat a new currency has in
  circulation.
- `MetaVifi_exitmath_point_lemma.spec`: ExitMath's real optimalR at the single contraction point, one FT out.
- `MetaVifi_exitmath_price_lift_point_lemma.spec`: ExitMath's real optimalR for 1,000,000 fiat tokens after one caller's
  price lift.
- `MetaVifi_exitmath_print_pool_lemmas.spec`: at the print pool, an exit lands within one wei of its exact root.
- `MetaVifi_exitmath_print_pool_lemmas_high_fiat_run.spec`: runs the print pool's two root-side lemmas on the higher
  fiat.
- `MetaVifi_exitmath_print_pool_lemmas_low_fiat_run.spec`: runs the print pool's two root-side lemmas on the lower fiat.
- `MetaVifi_exitmath_root_agreement.spec`: below the overflow bound, the reverting exit root can refuse an input and
  size an exit above zero.
- `MetaVifi_exitmath_round_trip_fall_point_lemma.spec`: ExitMath's real optimalR for the fiat a 50,500 USDC purchase
  buys after a 10% rate fall.
- `MetaVifi_exitmath_round_trip_point_lemma.spec`: ExitMath's real optimalR for the fiat a 1,000 USDC purchase buys
  after a 5% rate rise.
- `MetaVifi_exitmath_shift_up_ceil.spec`: ExitMath's rounded-up shift is the shifted value rounded up.
- `MetaVifi_math_slice_exit_dust.spec`: how far below the most it can afford an exact-in exit buys.
- `MetaVifi_math_slice_exit_dust_cut.spec`: how far below its best size an exact-in exit cut to whole raw USDC units
  buys.
- `MetaVifi_math_slice_exit_dust_cut_bracket_run.spec`: runs the cut exit's shortfall, its divisions bracketed by
  products.
- `MetaVifi_math_slice_exit_dust_cut_real_rate.spec`: what an exact-in exit cut to whole raw USDC units can park at a
  real rate.
- `MetaVifi_math_slice_exit_root.spec`: an exit is at most the exact smaller root, and at most what its fiat buys at
  spot.
- `MetaVifi_math_slice_exit_root_exact_answers_run.spec`: runs the exit root's rule, its divisions, roots, log and
  shifts bracketed.
- `MetaVifi_math_slice_exit_split.spec`: two exact-in exits redeem no more USDC than one of their sum.
- `MetaVifi_math_slice_exit_split_cut.spec`: two exact-in exits cut to raw USDC units redeem no more than one of their
  sum.
- `MetaVifi_math_slice_exit_split_cut_bracket_run.spec`: runs the cut split, its divisions bracketed by products.
- `MetaVifi_math_slice_net_width_light.spec`: whether the exact-output net is computed at any admitted rate, its width
  facts stated apart.
- `MetaVifi_math_slice_root_width.spec`: whether the exit root and the exact-output net are computed for real amounts at
  every rate.
- `MetaVifi_math_slice_root_width_bracket_run.spec`: runs the root width rules, each division, root, log and shift
  bracketed.
- `MetaVifi_math_slice_root_width_exit_light.spec`: whether the exit root is computed for real amounts at any rate, its
  shift fact stated apart.
- `MetaVifi_math_slice_root_width_free_answers_run.spec`: runs the exit root's width rule, roots and mulDiv quotients
  answered freely.
- `MetaVifi_math_slice_root_width_shifted_run.spec`: the width rule where the terms are shifted, answers free.
- `MetaVifi_math_slice_root_width_unshifted_run.spec`: the width rule where no term is shifted, answers free.
