# Exit sizing

These rules run ExitMath's exit sizing on the real maths bodies. They bound an exit's size against the exact
root of its equation, state when the root is computed for real amounts, and how much a whole-dollar cut
leaves unspent. Files are listed by name prefix.

- `MetaVifi_exitmath_*`: ExitMath sizes an exit at the print pool under two wei short of its exact root and under one wei past it, its reverting root, and the exits at the genesis capacity point, at rest and with one RT sold there, and at the single contraction point.
- `MetaVifi_exitmath_shift_up_ceil.spec`: on the patched copy of ExitMath whose `_shiftUp` is internal, its rounded-up shift is value over 2^shift rounded up.
- `MetaVifi_math_slice_exit_root.spec`: whether an exit's size is at most the exact smaller root of its equation, below the RT reserve.
- `MetaVifi_math_slice_exit_dust*`: how much FT an exit cut to whole dollars leaves unspent, and how far short of its best size it falls.
- `MetaVifi_math_slice_root_width*`: whether the exit root, at any rate of 128 bits, and the exact-output net, at a rate the gate admits, are computed for real amounts.
- `MetaVifi_math_slice_root_width_free_answers_run.spec`: the exit root's rule with roots and quotients answered freely, which can add a failure, never hide one.
