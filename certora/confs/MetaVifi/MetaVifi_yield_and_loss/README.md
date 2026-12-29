Run settings: the yield mark: how it books a venue's gain, and the order in which a loss is met.

Files:
- `waterfall_slice.conf`: the mark's float bound and loss order.
- `waterfall_slice_absorb_friction.conf`: a payout's friction past the free float on live hubs, fee books and headroom.
- `waterfall_slice_backing_part_loop2.conf`: the gain step's backing part on the books before it, mulDiv bracketed, loop
  bound 2.
- `waterfall_slice_gain_no_live_example.conf`: from one start: a mark a day after the last currency closed, one venue in
  gain.
- `waterfall_slice_gain_step_books.conf`: one venue's gain step moves the books and the watermarks by the same amount.
- `waterfall_slice_gain_step_own.conf`: one gain step raises only its own venue's watermark, by the gain it books.
- `waterfall_slice_high_level.conf`: the mark moves the books by the watermarks, its pending credit and write-offs.
- `waterfall_slice_hub_stage.conf`: the raise's hub stage on live hubs only.
- `waterfall_slice_loss_writeoff.conf`: the loss step: the books move by the watermarks and an emptied venue's
  write-off.
- `waterfall_slice_pending_step.conf`: the mark's pending-gain credit after the venue loop: books, frame, float.
- `waterfall_slice_principal.conf`: the mark's float bound and loss order, each venue's principal answered.
- `waterfall_slice_reachability.conf`: the witnesses that the mark reaches each stage, a shortfall and a gain.
- `waterfall_slice_reachability_principal.conf`: principal answered: the mark can lower the float and return a
  shortfall.
- `waterfall_slice_redemption_loss_step_headroom.conf`: one loss step returns a shortfall only once every live headroom
  is spent.
- `waterfall_slice_redemption_loss_step_headroom_principal.conf`: one loss step's shortfall past every headroom.
- `waterfall_slice_redemption_loss_step_principal.conf`: principal answered: one loss step keeps a live escrow over its
  redemption supply.
- `waterfall_slice_redemption_supply.conf`: the mark keeps a live currency's escrow over its redemption supply.
- `waterfall_slice_rent_book_loop2.conf`: the rent book rule at loop bound 2 (at most two venues and two currencies).
- `waterfall_slice_second_mark_gain_loop2.conf`: a second mark books at most the rounding remainder, loop bound 2.
- `waterfall_slice_second_mark_loss_loop2.conf`: a second mark with nothing changed books no loss, loop bound 2.
- `waterfall_slice_watermark_rise_part_loop2.conf`: the gain step's watermark rise part by the sum it returns, mulDiv
  bracketed, loop bound 2.
- `waterfall_slice_written_down_venue_example.conf`: from one start: a venue written down to 40,000 USDC answers again
  at 100,000.
- `yield_and_loss_issue_restatements.conf`: a mark with no live currency, and a mark of one venue that completes.
- `yield_and_loss_issue_restatements_credit.conf`: the rate a gain is booked at, a credit is at most the gain.
