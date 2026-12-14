# The protocol's math

These rules run the protocol's own math: ExitMath's exit sizing, a mint's funding legs, the genesis arithmetic, the
protocol rate and the vpAMM's PoolManager balances. They state each computation's value or its bound against
the exact root or rate, and the direction it rounds. Files are listed by name prefix.

- `MetaVifi_delta_slice.spec`, `MetaVifi_varq_delta_slice.spec`: vpAMM position moves, depth removals and RT trades leave both open PoolManager balances unchanged. The `delta_slice`, `unit_tests_rho_point` and `unit_tests_rho_sale` configurations are retired: they model the v4 position and the `slot0` read that the vpAMM hook's reserve ledger replaced.
- `MetaVifi_varq_delta_slice_price_direction.spec`: a vpAMM sale of RT never raises RT's price in FT, and a buy never lowers it.
- `MetaVifi_math_slice.spec`: the maths scene, the real maths bodies with no core compiled; the maths files import it.
- `MetaVifi_math_slice_genesis*`: a genesis mints at the reference rate, pays the Issuer, seeds the vpAMM at the premium, debits the float.
- `MetaVifi_math_slice_gross_up.spec`: grossUp returns the least gross whose net after the rounded-up fee is exactly the net asked.
- `MetaVifi_math_slice_high_level.spec`, `MetaVifi_math_slice_depth_rate_floor.spec`: a mint's RT per dollar; a depth mint's rate.
- `MetaVifi_mint_legs_slice_rate_crossing.spec`: on the mint's two legs alone, a mint from below the oracle rate never ends past it, but for its legs' floors, whole and split at the redemption supply.
- `MetaVifi_mint_legs_slice_parity_floor.spec`: on the mint's two legs alone, a mint at parity never leaves the protocol rate below the oracle rate, but for its fiat leg's floor.
- `MetaVifi_rate_slice_floor.spec`: the protocol rate is the FT supply over the RT supply times 10^18, rounded down.
- `MetaVifi_unit_tests_*`: a reservation release, the rho after an RT sale, and a venue deposit's friction (also with the first-use rounding reserve).
