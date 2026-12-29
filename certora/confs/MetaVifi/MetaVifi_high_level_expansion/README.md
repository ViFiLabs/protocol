Run settings: an expansion and a mint end to end: fee, rounding, funding rate and headroom.

Files:
- `high_level_expansion_books_sum.conf`: an expansion raises the four books by its input, over the two sizing steps.
- `high_level_expansion_exact_in_parks_none.conf`: an exact-in expansion parks no fiat tokens, over the two sizing
  steps.
- `high_level_expansion_exact_out_parks_surplus.conf`: an exact-out expansion parks the fiat it made or bought past the
  amount, desk off.
- `high_level_expansion_fee.conf`: the expansion's fee booked rounded up, over the two sizing steps.
- `high_level_expansion_fee_exact_in.conf`: an exact-in expansion's fee booked rounded up, over the two sizing steps.
- `high_level_expansion_fee_exact_out.conf`: an exact-out expansion's fee booked rounded up, over the two sizing steps.
- `high_level_expansion_fee_genesis_witness.conf`: that the expansion fee's start can be reached, in the genesis scene,
  loops run once.
- `high_level_expansion_headroom_at_or_above.conf`: a desk-off expansion at or above the oracle rate never raises
  headroom.
- `high_level_expansion_headroom_floor.conf`: an expansion at any funding rate leaves headroom at zero or more.
- `high_level_expansion_mint_rounding.conf`: an expansion with the desk off mints its fiat rounded down, over the two
  sizing steps.
- `high_level_expansion_mint_rounding_bracket.conf`: a desk-off expansion mints its fiat rounded down, two sizing steps,
  mulDiv bracketed.
- `high_level_expansion_mint_rounding_desk_cut.conf`: an expansion with the desk off mints its fiat rounded down, the
  desk fill cut.
- `high_level_expansion_over_steps.conf`: an expansion's headroom, its two sizing steps answered by their own rules.
- `high_level_expansion_over_steps_witnessed.conf`: an expansion's headroom over its two sizing steps, with a witness of
  its own.
- `high_level_expansion_rate_floor.conf`: at pR at most oR an expansion lowers pR by rounding at most, over the sizing
  steps.
- `high_level_expansion_steps.conf`: MV-HL-02a and MV-HL-02b, the expansion sizing steps on the lambda and fundedR
  views.
- `high_level_expansion_vpamm_price.conf`: an expansion never raises the vpAMM's fiat price of a redemption token.
- `high_level_mint_step_rate.conf`: a mint's move of pR against the oracle rate, both halves, on the mint step harness.
- `high_level_mint_step_rate_at_the_rate.conf`: at the oracle rate a mint holds pR to its fiat floor, on the mint step
  harness.
- `high_level_mint_step_rate_at_the_rate_bracket.conf`: at the oracle rate a mint holds pR to its fiat floor, on the
  mint step harness, mulDiv bracketed.
- `high_level_mint_step_rate_crossing_supply_split.conf`: from below the oracle rate a mint never ends past it, split at
  the redemption supply.
- `high_level_mint_step_rate_held_size_point.conf`: MV-HL-248a, MV-HL-248's assert at one held-size point, on the mint
  step harness.
- `high_level_vpamm_price_claims.conf`: MV-HL-50, the vpAMM price at the claims, the fee payout and the share purchase.
- `high_level_vpamm_price_depth.conf`: MV-HL-50, the vpAMM price at a depth addition.
- `high_level_vpamm_price_depth_removal.conf`: MV-HL-50, the vpAMM price at a depth removal.
- `high_level_vpamm_price_hub.conf`: MV-HL-50, the vpAMM price at the three hub calls.
- `high_level_vpamm_price_other_doors.conf`: MV-HL-50, the vpAMM price at every function the other price files leave
  out.
- `high_level_vpamm_price_settings.conf`: MV-HL-50, the vpAMM price at the settings and the vault's bookings.
- `high_level_vpamm_price_venues.conf`: MV-HL-50, the vpAMM price at the venue calls.
