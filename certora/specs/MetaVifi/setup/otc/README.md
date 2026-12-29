The desk's scene and the starting points of its fills and round trips.

Files:
- `MetaVifi_desk_opening_price_light_cuts.spec`: the core's code that a purchase at the opening-price point never
  reaches.
- `MetaVifi_desk_opening_price_light_divisions.spec`: the divisions of the purchase at the opening-price point, each
  with its exact quotient.
- `MetaVifi_desk_opening_price_point_definitions.spec`: the point of the desk's fill at the block's opening price.
- `MetaVifi_desk_same_block_trip_light_cuts.spec`: what the desk's sale and way back in one block never run, cut, and
  its stored record by fields.
- `MetaVifi_desk_same_block_trip_light_divisions.spec`: the divisions of the desk's sale and way back in one block, each
  with its exact quotient.
- `MetaVifi_desk_whole_fill_point_definitions.spec`: the points where the desk fills a whole trade.
- `MetaVifi_fresh_desk_definitions.spec`: a desk that has never filled, its running totals at zero.
- `MetaVifi_fresh_desk_exact_payer_definitions.spec`: the same desk with no rent accrued, and a caller that pays
  exactly what is owed.
- `MetaVifi_held_purchase_sale_cuts.spec`: the core's code that a sale from the held-purchase or the price-lift start
  never reaches.
- `MetaVifi_held_purchase_sale_point_definitions.spec`: NGN with its desk open to buy.
- `MetaVifi_next_block_desk_fill_point_definitions.spec`: NGN with its desk open, a block after a holder has sold all
  its fiat tokens.
- `MetaVifi_otc_slice_definitions.spec`: the OTC slice spec's methods entries and helpers.
- `MetaVifi_otc_slice_definitions_band.spec`: the setup of the desk's bound on nav, over the harness's real reads and
  the exit root.
- `MetaVifi_otc_slice_definitions_door_mint.spec`: the setup of the rules that weigh a forward fill against the mint
  price.
- `MetaVifi_otc_slice_definitions_fill_rate.spec`: the setup of the rules that bound a forward fill's FT per net dollar.
- `MetaVifi_otc_slice_definitions_free_clip.spec`: the setup of the round trip that holds whatever its fills' clips let
  through.
- `MetaVifi_otc_slice_definitions_free_standing.spec`: the setup of the round trip that rests on the street price alone.
- `MetaVifi_otc_slice_definitions_same_block_trip_point.spec`: NGN just after its registration with the desk open both
  ways.
- `MetaVifi_price_lift_sale_point_definitions.spec`: NGN with its desk open to buy, before and a day after one caller
  lifts the street price.
- `MetaVifi_same_block_desk_fill_cuts.spec`: the core's code that a purchase from the same-block or the next-block start
  never reaches.
- `MetaVifi_same_block_desk_fill_point_definitions.spec`: NGN with its desk open, in a block where a holder has already
  sold fiat tokens.
