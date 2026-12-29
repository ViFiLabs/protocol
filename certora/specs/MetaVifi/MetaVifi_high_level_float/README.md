Draws, manager fees, hub moves and reservations against the float an unbooked loss leaves.

Files:
- `MetaVifi_high_level_float_draw_dust.spec`: a float draw past what the loss leaves, against the rounding dust the core
  tolerates.
- `MetaVifi_high_level_float_draw_dust_free_delivery_run.spec`: the draw past the float above the dust, with the draw's
  top-up of idle USDC answered free.
- `MetaVifi_high_level_float_draw_past_the_loss_run.spec`: a draw past the float net of a loss of one unit, paid from
  idle USDC.
- `MetaVifi_high_level_float_one_venue_answer_run.spec`: runs the float's bounds, each venue answering alike on every
  read in a rule.
- `MetaVifi_high_level_float_views_free_nav_run.spec`: runs the deployable float against the unreserved float, the NAV
  free per call.
- `MetaVifi_high_level_float_whole_reserved_float_example.spec`: one claim draws the whole float while a venue is one
  unit down.
- `MetaVifi_high_level_hub_and_venue.spec`: a hub move shifts exactly its amount and moves no USDC.
- `MetaVifi_high_level_hub_doors.spec`: what a hub move, a push and a conversion leave.
- `MetaVifi_high_level_hub_moves_nav.spec`: a hub or headroom move leaves the books nav sums, and the parked books, as
  they were.
- `MetaVifi_high_level_hub_moves_tokens.spec`: what a hub or headroom move leaves of the core's tokens.
- `MetaVifi_high_level_venue_deposit_buffer.spec`: a venue deposit costs the float what its watermark leaves, plus the
  rounding buffer it adds.
