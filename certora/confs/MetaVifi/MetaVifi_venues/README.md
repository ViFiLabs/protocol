Run settings: the yield venues: what a mark, a payout, a listing or a write-down does to each.

Files:
- `venue_delist_dead_venue_example.conf`: from one start: a closed venue that lost its whole deposit of 100,000 USDC is
  delisted.
- `venue_delist_two_retirements_dust.conf`: how far two venues retired with their basis can pass the rounding reserve.
- `venue_delist_two_retirements_point.conf`: from one start: two dust venues retired with their basis against one
  rounding reserve.
- `venue_delist_written_down.conf`: delisting a venue written down to zero value, with and without its basis.
- `venue_delist_written_down_admitted.conf`: delisting a venue written down to zero, with and without its basis, venues
  as listed.
- `venue_limit.conf`: a fifth venue is refused and a fourth can be listed, loop bound 5.
- `venue_slice.conf`: the mark and the payout past a refusing venue.
- `venue_slice_emptied_venue_example.conf`: from one start: a mark after a payout emptied a venue whose value read then
  fails.
- `venue_slice_fund_asks.conf`: the payout's ask to the first venue and a zero report read as unknown.
- `venue_slice_fund_charge.conf`: MV-HL-365, what a payout's venue funding covers and returns, and MV-RC-290.
- `venue_slice_fund_exactly_paid.conf`: a payout's funding from venues that pay exactly their ask.
- `venue_slice_fund_pocket_whole_value.conf`: a payout refused in part and paid from the whole value.
- `venue_slice_fund_watermark.conf`: a payout's pull past a venue's watermark and the unbooked gain it takes out.
- `venue_slice_fund_watermark_fixed.conf`: a payout's pull booked in the watermark or the pending gain.
- `venue_slice_fund_watermark_fixed_open_reach.conf`: an open venue's pull booked with part of it in the pending gain.
- `venue_slice_fund_watermark_fixed_open_reach_admitted.conf`: an open venue's pull booked with part of it in the
  pending gain, venues as listed.
- `venue_slice_mark_backing.conf`: a mark whose read backing covers the books writes nothing down.
- `venue_slice_mark_backing_bracket.conf`: MV-HL-277, the mark backing rule, mulDiv bracketed by products.
- `venue_slice_mark_backing_credit.conf`: MV-HL-277, the mark backing rule, the books kept as one total.
- `venue_slice_mark_empty_venue.conf`: a covered mark clears the watermark of a venue whose principal reads zero.
- `venue_slice_mark_empty_venue_books.conf`: a covered mark over a venue whose principal reads zero keeps the float and
  the books.
- `venue_slice_mark_empty_venue_books_bracket.conf`: MV-HL-303, the empty venue books rule, mulDiv bracketed by
  products.
- `venue_slice_mark_empty_venue_books_credit.conf`: MV-HL-303, the empty venue books rule, the books kept as one total.
- `venue_slice_mark_parts.conf`: a mark clears a trusted venue's freeze clock.
- `venue_slice_mark_parts_running_clock.conf`: a mark clears a trusted venue's running freeze clock, from one start.
- `venue_slice_mark_principal.conf`: a mark on an empty silent venue, the venue answering its principal read.
- `venue_slice_pull_gain.conf`: a payout books an open venue's pay, less friction, as watermark fall or pending gain.
- `venue_slice_pull_gain_admitted.conf`: a payout books an open venue's pay, less friction, venues as listed.
- `venue_slice_pull_gain_full_pull_admitted.conf`: a pull that empties an open venue and what it books, venues as
  listed.
- `venue_slice_pulled_gain_example.conf`: from one start: a payout takes 260,500 USDC from an open venue marked at
  260,000.
- `venue_slice_short_withdrawal_example.conf`: from one start: a payout of 100,000 USDC whose first venue pays and
  returns no data.
- `venue_slice_silent_first_no_gain.conf`: a silent first venue's held value funds no gain on the second.
- `venue_slice_silent_venue_example.conf`: from one start: a mark books a loss of 1,000 USDC beside a silent venue.
- `venue_slice_watermark_credit.conf`: the whole mark's watermark rule, a credit is at most the gain.
- `venue_status_frozen.conf`: the frozen sum holds each silent venue inside its window.
- `venue_status_short_return.conf`: a venue's short value return and the status call.
- `venue_status_short_return_admitted.conf`: a venue's short value return and the status call, read gas and age as
  listed.
- `venues_write_down_checks_raise_stand_in.conf`: three refusals of the write-down, the raise as a stand-in.
- `venues_write_down_raise_stand_in.conf`: the write-down's value check and its witness, the raise as a stand-in.
- `venues_write_down_trusted_read_raise_stand_in.conf`: the write-down refuses a venue whose read is trusted, the raise
  as a stand-in.
- `venues_write_down_value_raise_stand_in.conf`: the value a write-down leaves, the raise as a stand-in.
