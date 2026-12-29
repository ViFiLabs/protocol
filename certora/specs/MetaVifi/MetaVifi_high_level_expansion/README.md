An expansion and a mint end to end: fee, rounding, funding rate and headroom.

Files:
- `MetaVifi_high_level_expansion_fee.spec`: what an expansion books, charges and parks, and how it moves the rate and
  the pool price.
- `MetaVifi_high_level_expansion_fee_by_sign.spec`: an expansion's fee is booked rounded up, desk off, once per sign of
  the amount.
- `MetaVifi_high_level_expansion_fee_genesis_witness.spec`: that the start of the expansion fee rule can be reached, in
  the genesis scene.
- `MetaVifi_high_level_expansion_headroom_at_or_above.spec`: expansion headroom at or above the oracle rate, over its
  two sizing steps.
- `MetaVifi_high_level_expansion_headroom_floor.spec`: an expansion leaves the escrow covering the redemption supply.
- `MetaVifi_high_level_expansion_mint_rounding.spec`: an expansion with the desk off mints at most its net dollars'
  worth of fiat.
- `MetaVifi_high_level_expansion_mint_rounding_bracket_run.spec`: runs the expansion's fiat mint, mulDiv bracketed by
  products.
- `MetaVifi_high_level_expansion_mint_rounding_desk_cut_run.spec`: the expansion's fiat mint with the desk's forward
  fill set by its price.
- `MetaVifi_high_level_expansion_over_steps_run.spec`: runs expansion headroom, its sizing steps answered by their
  rules.
- `MetaVifi_high_level_expansion_over_steps_witnessed.spec`: an expansion's headroom over its two sizing steps, with a
  witness of its own.
- `MetaVifi_high_level_expansion_steps.spec`: the funding rate at or below the oracle rate, and the RT it funds.
- `MetaVifi_high_level_mint_step_rate.spec`: a mint's rate step below the oracle rate.
- `MetaVifi_high_level_mint_step_rate_at_the_rate.spec`: a mint at the oracle rate never raises the protocol rate.
- `MetaVifi_high_level_mint_step_rate_at_the_rate_bracket_run.spec`: runs the mint at the oracle rate, mulDiv bracketed
  by products.
- `MetaVifi_high_level_mint_step_rate_crossing_supply_split_run.spec`: a mint from below the oracle rate, split at the
  redemption supply it prices up to.
- `MetaVifi_high_level_mint_step_rate_held_size_point.spec`: one held-size point: a mint from below the oracle rate
  never ends past it.
