Run settings: the protocol's own math: funding legs, genesis sums, the protocol rate and pool balances.

Files:
- `delta_slice.conf`: the core's vpAMM trades settle both legs.
- `high_level_lock_rate_purchase_point.conf`: from one start: the rate a termination locks before and after one
  purchase.
- `high_level_release_float.conf`: a reservation release and the float it leaves.
- `high_level_rho_point.conf`: rho against the pool's own price at one pool price, FT as currency0.
- `high_level_venue_deposit_friction_first_use.conf`: a venue deposit's friction with the first-use rounding reserve.
- `math_slice_depth_rate_floor.conf`: a depth mint at or below the oracle rate lowers the protocol rate by at most
  rounding.
- `math_slice_genesis_debit.conf`: a genesis debits the float nine tenths of the provision within two units.
- `math_slice_genesis_fiat_leg.conf`: construct mints the fiat leg at the reference rate.
- `math_slice_genesis_issuer.conf`: construct gives the Issuer a tenth of the provision.
- `math_slice_genesis_pool_price.conf`: construct opens the vpAMM at the premium.
- `math_slice_genesis_stake_cover.conf`: a genesis stake covers the Issuer's fiat at the mark's divisor.
- `math_slice_genesis_zero_leg.conf`: construct refuses a zero vpAMM fiat leg.
- `math_slice_gross_up.conf`: grossUp is the least gross whose net is exactly the request.
- `math_slice_high_level.conf`: a mint gives at most one RT per dollar, plus headroom above one.
- `math_slice_issuer_stake.conf`: the Issuer's stake is never below a tenth of the provision.
- `math_soundness_genesis_parked.conf`: construct parks the mint less the pool seed and the Issuer's fiat.
- `mint_legs_slice_rate_by_roundings.conf`: a mint from at or below the oracle rate, its roundings stated apart.
- `mint_legs_slice_rate_crossing.conf`: from below the oracle rate a mint never ends past it, at parity never below.
- `mint_legs_slice_rate_crossing_parity.conf`: at parity a mint never ends below the oracle rate, from one start.
- `mint_legs_slice_rate_crossing_rate_rise.conf`: from below the oracle rate a mint never ends past it, from one start.
- `rate_slice_floor.conf`: the protocol rate is the supply ratio rounded down.
- `varq_delta_slice.conf`: the core's vpAMM swaps settle both legs.
- `varq_delta_slice_price_direction.conf`: which way the core's vpAMM sale and buy of RT move the price.
