One operation end to end: the books an expansion, an exit or a hub move changes, and by how much.

Files:
- `MetaVifi_high_level.spec`: headroom, the rates, depth, the float and the vault's calls, one currency.
- `MetaVifi_high_level_contraction_books_sum.spec`: a contraction lowers the escrow, hub and fee books by exactly its
  payout.
- `MetaVifi_high_level_contraction_headroom.spec`: a contraction never lowers headroom, whole and with the OTC desk off
  and on.
- `MetaVifi_high_level_curator_defend_run.spec`: runs the Curator's defend rule from one start, the Allocator's daily
  cap spent.
- `MetaVifi_high_level_curator_defend_unspent_cap_run.spec`: runs the two Curator's defend rules from one start, the
  Allocator's daily cap not spent yet.
- `MetaVifi_high_level_deposit_zeroes_watermark_run.spec`: runs the zeroed watermark rule from one start, a venue marked
  at one raw unit.
- `MetaVifi_high_level_exit_rate_rise_exact_in.spec`: how far an exact-in or exact-out exit raises the protocol rate.
- `MetaVifi_high_level_exit_rate_steps.spec`: an exit's book step: its rate, the escrow, the headroom, the fee books and
  the payout.
- `MetaVifi_high_level_issue_restatements.spec`: the drawable reservation while a loss is unbooked.
- `MetaVifi_high_level_otc_held_purchase_sale_point.spec`: the desk buys back fiat tokens a caller has held for 53 days.
- `MetaVifi_high_level_otc_next_block_fill_point.spec`: the desk's fill a block after a sale, paid with the USDC of that
  sale.
- `MetaVifi_high_level_otc_opening_price_point.spec`: the desk's fill against the same expansion without the desk, at
  one point.
- `MetaVifi_high_level_otc_opening_price_point_light_run.spec`: the opening-price rule with the code its purchase never
  reaches cut away.
- `MetaVifi_high_level_otc_price_lift_exit_point.spec`: a sale a day after one caller lifts the price, through the
  core's own exit.
- `MetaVifi_high_level_otc_price_lift_sale_point.spec`: the desk a day after one caller lifts the price inside a
  transaction.
- `MetaVifi_high_level_otc_same_block_desk_shut_point.spec`: the purchase after a sale in the same block, with the desk
  shut.
- `MetaVifi_high_level_otc_same_block_fill_point.spec`: the desk's fill after a sale in the same block, from one real
  start.
- `MetaVifi_high_level_otc_whole_fill_point.spec`: the price of a trade the desk fills whole, one point per function.
- `MetaVifi_high_level_round_trip_equal_rates.spec`: a purchase of fiat tokens and their sale back at equal rates.
- `MetaVifi_high_level_round_trip_equal_rates_light_run.spec`: runs the round trip at equal rates, with the code it
  never uses answered.
- `MetaVifi_high_level_round_trip_rate_fall_purchase.spec`: what a purchase of fiat tokens right after a rate fall
  leaves.
- `MetaVifi_high_level_round_trip_rate_fall_sale.spec`: the sale of fiat tokens just bought after a rate fall.
- `MetaVifi_high_level_round_trip_rate_rise_purchase.spec`: what a purchase of fiat tokens right after a rate rise
  leaves.
- `MetaVifi_high_level_round_trip_rate_rise_sale.spec`: the sale of fiat tokens just bought after a rate rise.
- `MetaVifi_high_level_venue_loss_restatements.spec`: a contraction's headroom and books rules with the venue loss on a
  payout.
- `MetaVifi_high_level_venue_loss_restatements_books_sum_run.spec`: runs the exit's payout rule, the fill search free
  and mulDiv bracketed.
- `MetaVifi_high_level_venue_loss_restatements_desk_off_run.spec`: runs the exit headroom rule with the desk off, the
  reverse desk answered.
- `MetaVifi_high_level_venue_loss_restatements_free_clip_run.spec`: runs two exit headroom rules, the fill search free.
