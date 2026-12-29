The yield mark: how it books a venue's gain, and the order in which a loss is met.

Files:
- `MetaVifi_waterfall_slice.spec`: yield and loss marks of the waterfall.
- `MetaVifi_waterfall_slice_backing_part.spec`: gain cap, backing part: gains stay within the read backing.
- `MetaVifi_waterfall_slice_gain_no_live_example.spec`: a mark a day after the last currency closed, one venue in gain.
- `MetaVifi_waterfall_slice_gain_step_books.spec`: a venue's gain step moves the books and the watermarks by the same
  amount.
- `MetaVifi_waterfall_slice_gain_step_own.spec`: a venue's gain step raises only its own watermark.
- `MetaVifi_waterfall_slice_high_level.spec`: a mark moves the books by the watermarks, the pending credit and
  write-offs.
- `MetaVifi_waterfall_slice_hub_stage.spec`: a loss's hub stage takes at most its need, from live hubs only.
- `MetaVifi_waterfall_slice_loss_writeoff.spec`: a loss step moves the books by the watermarks' change plus an emptied
  venue's write-off.
- `MetaVifi_waterfall_slice_pending_step.spec`: the pending credit books exactly what it takes off the pending gain, to
  live escrows only.
- `MetaVifi_waterfall_slice_principal_run.spec`: runs the whole mark's float bound and loss order, each venue's
  principal answered.
- `MetaVifi_waterfall_slice_reachability.spec`: a mark can carry a loss down each stage, return a shortfall, and book a
  gain.
- `MetaVifi_waterfall_slice_reachability_principal_run.spec`: runs the mark's float and shortfall witnesses, each
  venue's principal answered.
- `MetaVifi_waterfall_slice_redemption.spec`: a yield mark never takes a live escrow below its redemption value.
- `MetaVifi_waterfall_slice_redemption_loss_step.spec`: one loss step keeps a live escrow over its redemption value.
- `MetaVifi_waterfall_slice_redemption_loss_step_headroom.spec`: a loss step returns a shortfall only once headroom is
  spent.
- `MetaVifi_waterfall_slice_redemption_loss_step_headroom_principal_run.spec`: runs the loss step's shortfall past every
  headroom, each principal read.
- `MetaVifi_waterfall_slice_redemption_loss_step_principal_run.spec`: runs one loss step's cover of a live escrow, each
  venue's principal answered.
- `MetaVifi_waterfall_slice_second_mark_loss.spec`: a second mark with nothing changed books no loss, and what it can
  gain.
- `MetaVifi_waterfall_slice_watermark_rise_part.spec`: gain cap, watermark part: its sum is the watermark's rise.
- `MetaVifi_waterfall_slice_written_down_venue_example.spec`: a mark after a written-down venue answers again.
- `MetaVifi_yield_and_loss_issue_restatements.spec`: what a mark books at most, and what it books with no live currency.
- `MetaVifi_yield_and_loss_issue_restatements_credit_run.spec`: runs the gain rate rule, the books' sums and splits left
  out.
