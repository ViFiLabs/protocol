The protocol's own math: funding legs, genesis sums, the protocol rate and pool balances.

Files:
- `MetaVifi_delta_slice.spec`: each vpAMM position move leaves the protocol's open pool balances.
- `MetaVifi_high_level_lock_rate_purchase_point.spec`: the rate a termination locks, before and after one 1,000 USDC
  purchase from one real start.
- `MetaVifi_high_level_release_float.spec`: a reservation release lowers the reservation and leaves the float.
- `MetaVifi_high_level_rho_point.spec`: at one pool price, the protocol rate reads at most one wei above the pool's own
  price.
- `MetaVifi_high_level_venue_deposit_friction_first_use.spec`: a venue deposit's friction with the first-use rounding
  reserve.
- `MetaVifi_math_slice.spec`: the maths scene, the real maths bodies with no core compiled.
- `MetaVifi_math_slice_depth_rate_floor.spec`: a depth mint lowers a rate at or below the oracle's by rounding at most.
- `MetaVifi_math_slice_genesis.spec`: what construct mints, debits, stakes and refuses at genesis, and grossUp's least
  gross.
- `MetaVifi_math_slice_high_level.spec`: a mint gives at most one RT per dollar, plus headroom above one.
- `MetaVifi_math_soundness_genesis_parked.spec`: the real construct parks the fiat that the genesis scene's factory
  model answers.
- `MetaVifi_mint_legs_slice_rate_by_roundings.spec`: a mint from at or below the oracle rate, its roundings stated
  apart.
- `MetaVifi_mint_legs_slice_rate_crossing.spec`: a mint from below or at the oracle rate never ends past or below it.
- `MetaVifi_mint_legs_slice_rate_crossing_parity_run.spec`: runs its parity rule from one start, just after a
  registration.
- `MetaVifi_mint_legs_slice_rate_crossing_rate_rise_run.spec`: runs its three rules from below the oracle rate from one
  start, after a rate rise.
- `MetaVifi_rate_slice_floor.spec`: the protocol rate is the FT supply over the RT supply times 10^18, rounded down.
- `MetaVifi_varq_delta_slice.spec`: a pool sale or buy of RT leaves the protocol's open pool balances.
- `MetaVifi_varq_delta_slice_price_direction.spec`: a vpAMM sale of RT never raises RT's price in FT, and a buy never
  lowers it.
