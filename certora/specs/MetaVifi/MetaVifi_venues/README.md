# Yield venues

The core deploys float to yield venues, reads their value at each yield mark and draws on them for payouts. These
rules state how a mark moves each venue's watermark and freeze clock, how a payout picks venues and when it refuses,
and how a silent venue counts.

- `MetaVifi_venue_delist_written_down.spec`: whether a venue written down to zero value can leave the list while it still holds a basis.
- `MetaVifi_venue_delist_written_down_admitted_run.spec`: its two reaches, each listed venue as listAdapter admits it.
- `MetaVifi_venue_slice.spec`: a mark keeps a failing venue's watermark; a payout skips a failing venue and draws on the next.
- `MetaVifi_venue_slice_fund_asks.spec`: what a payout asks of the first venue, and whether a venue reporting nothing payable is asked.
- `MetaVifi_venue_slice_fund_watermark*`: whether a payout takes a venue's unbooked gain out unbooked, or books all it consumed in the watermark or the pending gain.
- `MetaVifi_venue_slice_gain_backing.spec`: with the first venue silent, a mark books a gain only if what it read tops float and manager fees.
- `MetaVifi_venue_slice_mark_clock.spec`: a mark stamps a silent venue's freeze clock once and returns its watermark rise as its gain.
- `MetaVifi_venue_slice_mark_empty_venue*`: a covered mark clears each empty venue's watermark, keeps the float and every book and lowers no other watermark.
- `MetaVifi_venue_slice_mark_parts.spec`: a mark keeps the second venue's watermark on a failed read; a trusted read keeps its freeze clock at zero.
- `MetaVifi_venue_slice_pull_gain.spec`: whether a payout books all an open venue pays, the part above the value it consumed too, or all but the friction; a full pull can book none of the yield left.
- `MetaVifi_venue_slice_pull_gain_admitted_run.spec`: the booking rules and their reaches, each listed venue as listAdapter admits it.
- `MetaVifi_venue_status_frozen.spec`: a silent venue counts in the frozen sum exactly while its window is open or unstamped.
- `MetaVifi_venue_status_short_return.spec`: whether a value read under 32 bytes can make `status` revert.
- `MetaVifi_venue_status_short_return_admitted_run.spec`: that a short value read never reverts `status`, the venues' gas and age as admitted.
- `MetaVifi_venue_status_silent_window.spec`: how a venue silent past its freeze window counts against its watermark.
- `MetaVifi_venue_status_silent_window_admitted_run.spec`: the same, the stand-ins as a deployment lists them.
