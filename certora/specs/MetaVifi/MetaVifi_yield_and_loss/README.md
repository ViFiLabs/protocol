# Yield marks and the loss waterfall

A yield mark reads the venues and books their gain or loss. A loss runs down a waterfall: the vault's float first, then
every live hub, then every vault fee share, then the escrows, and any rest comes back as a shortfall. These rules state
each stage and each venue's gain and loss step; files are listed by name prefix.

- `MetaVifi_waterfall_slice.spec`: a mark spends the float before any hub, returns a shortfall only past the float, hubs and fee shares, and spares terminated currencies.
- `MetaVifi_waterfall_slice_gain_rate.spec`: whether a mark books at most seven days of gain at 50 % a year on a venue's watermark.
- `MetaVifi_waterfall_slice_gain_rate_admitted_run.spec`: that a mark books at most a week at the top gain rate, over the slice's admitted start, ids, books and venue.
- `MetaVifi_waterfall_slice_gain_no_live*`: with no live currency, whether a mark books the gain the backing covers.
- `MetaVifi_waterfall_slice_gain_step_own.spec`: a venue's gain step raises only its own watermark.
- `MetaVifi_waterfall_slice_gain_step_books.spec`: a venue's gain step moves the books and the watermarks by the same amount.
- `MetaVifi_waterfall_slice_backing_part.spec`, `MetaVifi_waterfall_slice_watermark_rise_part.spec`: a gain step's booking and watermark rise.
- `MetaVifi_waterfall_slice_high_level.spec`: a yield mark moves the books by the watermarks' change and the pending credit, plus write-offs within the emptied venues' falls, for a registry of at most three venues (loop bound 3).
- `MetaVifi_waterfall_slice_loss_writeoff.spec`: a loss step moves the books by the watermarks' change plus an emptied venue's write-off.
- `MetaVifi_waterfall_slice_hub_stage.spec`: the hub stage of a loss takes at most its need, from live hubs only.
- `MetaVifi_waterfall_slice_pending_step.spec`: the pending credit books exactly what it takes off the pending gain, to live escrows only.
- `MetaVifi_waterfall_slice_redemption*`: a mark keeps a live escrow at its redemption supply's value; a shortfall only after all headroom.
- `MetaVifi_waterfall_slice_reachability.spec`: a mark can carry a loss down each stage, return a shortfall, and book a gain.
