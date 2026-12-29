Run settings: one operation end to end: the books an expansion, an exit or a hub move changes, and by how much.

Files:
- `high_level.conf`: contractions, excess conversion, the funding rate, a Curator's defend, the fee split, depth
  additions and the vault's calls.
- `high_level_contraction_books_sum.conf`: a contraction pays out of the four books with its fee rounded up.
- `high_level_contraction_books_sum_venue_loss.conf`: MV-HL-195c, a contraction pays out of the books and at most the
  loss past the float.
- `high_level_contraction_books_sum_venue_loss_free_clip.conf`: MV-HL-195c, the fill's clip free and mulDiv bracketed,
  one assert at a time, loop bound 2.
- `high_level_contraction_headroom.conf`: MV-HL-04, a contraction never lowers headroom, loop bound 8.
- `high_level_contraction_headroom_desk_off.conf`: MV-HL-04's leg with the OTC desk off, loop bound 2.
- `high_level_contraction_headroom_desk_off_venue_loss.conf`: MV-HL-04f, MV-HL-04e's leg with the OTC desk off, loop
  bound 2.
- `high_level_contraction_headroom_desk_off_venue_loss_desk_answered.conf`: MV-HL-04f, the closed reverse desk answered
  and mulDiv bracketed, loop bound 2.
- `high_level_contraction_headroom_desk_on.conf`: MV-HL-04's leg with the OTC desk on, loop bound 8.
- `high_level_contraction_headroom_desk_on_venue_loss.conf`: MV-HL-04g, MV-HL-04e's leg with the OTC desk on, loop bound
  8.
- `high_level_contraction_headroom_desk_on_venue_loss_free_clip.conf`: MV-HL-04g, the reverse fill's clip answered free,
  loop bound 2.
- `high_level_contraction_headroom_venue_loss.conf`: MV-HL-04e, a contraction lowers headroom by at most the venue loss
  past the float.
- `high_level_contraction_headroom_venue_loss_free_clip.conf`: MV-HL-04e, the reverse fill's clip answered free, loop
  bound 2.
- `high_level_contraction_vpamm_price.conf`: a contraction never lowers the vpAMM's fiat price of a redemption token.
- `high_level_curator_defend.conf`: from one start: a Curator's defend after the Allocator spent its daily cap.
- `high_level_curator_defend_unspent_cap.conf`: from one start: a Curator's defend before the Allocator spends its daily
  cap.
- `high_level_deposit_zeroes_watermark.conf`: from one start: a deposit that takes a watermark of one raw unit to zero.
- `high_level_exit_rate_rise_exact_in.conf`: the exits' rise of the protocol rate, exact in and exact out, on the book
  step harness.
- `high_level_exit_rate_steps.conf`: an exit's book step, its rate, books and payout, on the book step harness.
- `high_level_issue_restatements.conf`: the draw ceiling against the reserved float net of the loss.
- `high_level_otc_held_purchase_sale_point.conf`: from one start: a held purchase sold to the desk against the USDC it
  cost, loops run once.
- `high_level_otc_next_block_fill_point.conf`: from one start: a desk fill a block after a sale against the fiat sold,
  loops run once.
- `high_level_otc_opening_price_point.conf`: the desk fills part of an expansion at one point, and the expansion alone,
  loops run once.
- `high_level_otc_opening_price_point_light.conf`: from one start, a desk fill at the block's opening price against the
  expansion alone.
- `high_level_otc_price_lift_exit_point.conf`: from one start: a sale through the exit a day after a price lift, loops
  run once.
- `high_level_otc_price_lift_sale_point.conf`: from one start: the desk a day after one caller lifts the price, loops
  run once.
- `high_level_otc_same_block_desk_shut_point.conf`: from one start: a purchase after a sale in the same block with the
  desk shut, loops run once.
- `high_level_otc_same_block_fill_point.conf`: from one start: a desk fill after a sale in the same block against
  minting, loops run once.
- `high_level_otc_whole_fill_point.conf`: the price of a trade the desk fills whole, one point per function, loops run
  once.
- `high_level_round_trip_equal_rates_light.conf`: fiat tokens bought and sold back at equal rates, the unused code
  answered.
- `high_level_round_trip_rate_fall_purchase.conf`: 50,500 USDC into fiat tokens after a rate fall, the books it leaves,
  loops run once.
- `high_level_round_trip_rate_fall_sale.conf`: fiat tokens bought after a rate fall sold back, one point, loops run
  once.
- `high_level_round_trip_rate_rise_purchase.conf`: 1,000 USDC into fiat tokens after a rate rise, one point, loops run
  once.
- `high_level_round_trip_rate_rise_sale.conf`: fiat tokens bought after a rate rise sold back, one point, loops run
  once.
