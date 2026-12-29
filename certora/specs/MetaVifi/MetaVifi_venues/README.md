The yield venues: what a mark, a payout, a listing or a write-down does to each.

Files:
- `MetaVifi_venue_delist_dead_venue_example.spec`: a venue that lost its whole deposit leaves the list.
- `MetaVifi_venue_delist_two_retirements_dust.spec`: how far two venues retired with their basis can pass the rounding
  reserve.
- `MetaVifi_venue_delist_two_retirements_point.spec`: two dust venues retired one after the other, from one start.
- `MetaVifi_venue_delist_written_down.spec`: whether a venue written down to zero value can leave the list while it
  still holds a basis.
- `MetaVifi_venue_delist_written_down_admitted_run.spec`: runs the reaches of delisting a venue written down to zero,
  venues as listed.
- `MetaVifi_venue_limit.spec`: a listing is refused while four venues are listed, and a fourth venue can be listed.
- `MetaVifi_venue_slice.spec`: what a yield mark does to the watermarks, and how a payout is funded.
- `MetaVifi_venue_slice_emptied_venue_example.spec`: a mark after a payout emptied a venue that had lost value.
- `MetaVifi_venue_slice_fund_asks.spec`: what a payout asks of the first venue, and whether a venue reporting nothing
  payable is asked.
- `MetaVifi_venue_slice_fund_charge.spec`: what a payout's venue funding returns.
- `MetaVifi_venue_slice_fund_exactly_paid.spec`: what a payout's funding keeps when every venue pays exactly its ask.
- `MetaVifi_venue_slice_fund_pocket_whole_value.spec`: a payout completes if the first venue refuses a part but holds
  its whole value, and that this can happen.
- `MetaVifi_venue_slice_fund_watermark.spec`: a payout can lower a venue's watermark by less than it takes, its
  principal left.
- `MetaVifi_venue_slice_fund_watermark_fixed.spec`: a payout books an honest open venue's part pull as watermark fall or
  pending gain.
- `MetaVifi_venue_slice_fund_watermark_fixed_open_reach.spec`: a payout can book part of an open venue's pull as pending
  gain.
- `MetaVifi_venue_slice_fund_watermark_fixed_open_reach_admitted_run.spec`: runs a payout that books part of a pull as
  pending gain, venues as listed.
- `MetaVifi_venue_slice_mark_backing.spec`: a covered mark with no zero-principal venue lowers no watermark and writes
  no book down.
- `MetaVifi_venue_slice_mark_backing_bracket_run.spec`: runs the mark backing rule, mulDiv bracketed by its two
  products.
- `MetaVifi_venue_slice_mark_backing_credit_run.spec`: runs the mark backing rule, the books kept as one total that each
  credit raises.
- `MetaVifi_venue_slice_mark_empty_venue.spec`: a covered mark clears the watermark of a venue whose principal reads
  zero.
- `MetaVifi_venue_slice_mark_empty_venue_books.spec`: a covered mark over an empty venue keeps the float and the books.
- `MetaVifi_venue_slice_mark_empty_venue_books_bracket_run.spec`: runs the empty venue books rule, mulDiv bracketed by
  products.
- `MetaVifi_venue_slice_mark_empty_venue_books_credit_run.spec`: runs the empty venue books rule, the books kept as one
  total.
- `MetaVifi_venue_slice_mark_parts.spec`: a mark that reads a venue trusted leaves its freeze clock at zero.
- `MetaVifi_venue_slice_mark_parts_running_clock_run.spec`: runs that rule from one start, the venue's clock running
  before the mark.
- `MetaVifi_venue_slice_mark_principal_run.spec`: runs the mark rule that turns on a venue's principal, which the venue
  answers.
- `MetaVifi_venue_slice_pull_gain.spec`: what a payout books of an open venue's pay, the part above the value it
  consumed too.
- `MetaVifi_venue_slice_pull_gain_admitted_run.spec`: the booking rule and the reaches, each listed venue as listAdapter
  admits it.
- `MetaVifi_venue_slice_pulled_gain_example.spec`: one point where a payout takes more than an open venue's watermark.
- `MetaVifi_venue_slice_short_withdrawal_example.spec`: a payout whose first venue pays and returns no data.
- `MetaVifi_venue_slice_silent_venue_example.spec`: a mark beside a silent venue that still holds its principal.
- `MetaVifi_venue_slice_watermark_credit_run.spec`: runs the whole mark's watermark rule, the books' sums and splits
  left out.
- `MetaVifi_venue_status_frozen.spec`: a silent venue counts as frozen exactly while its window is open or unstamped.
- `MetaVifi_venue_status_short_return.spec`: a short value read and the status call.
- `MetaVifi_venue_status_short_return_admitted_run.spec`: runs a venue's short value return and the status call, gas and
  age as listed.
- `MetaVifi_venues_issue_restatements.spec`: the Curator's write-down of a silent venue sets its watermark to the
  written value, and its five refusals.
- `MetaVifi_venues_write_down_checks_raise_stand_in.spec`: three of the write-down's refusals, the raise a stand-in.
- `MetaVifi_venues_write_down_raise_stand_in.spec`: the write-down's value check and its witness with the raise as a
  stand-in.
- `MetaVifi_venues_write_down_trusted_read_raise_stand_in.spec`: the write-down's refusal of a trusted venue.
- `MetaVifi_venues_write_down_value_raise_stand_in.spec`: the write-down's written value with the raise as a stand-in.
