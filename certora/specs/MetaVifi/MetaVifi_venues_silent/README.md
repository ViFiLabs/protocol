What a mark does to the watermark and freeze clock of a venue that does not answer.

Files:
- `MetaVifi_venue_slice_fixed_mark_clock.spec`: a mark stamps a silent venue's clock unless it reads zero principal.
- `MetaVifi_venue_slice_fixed_silent_second_watermark.spec`: a mark moves a silent second venue's watermark only down,
  and only at zero principal.
- `MetaVifi_venue_slice_fixed_silent_second_watermark_emptied_run.spec`: runs that rule from one start, the second
  venue's principal zero.
- `MetaVifi_venue_slice_fixed_silent_second_watermark_funded_run.spec`: runs that rule from one start, the second
  venue's principal above zero.
- `MetaVifi_venue_slice_fixed_silent_watermark.spec`: a mark moves a silent venue's watermark only down, and only at
  zero principal.
- `MetaVifi_venue_slice_second_clock.spec`: a mark that reads the second venue trusted clears its freeze clock.
- `MetaVifi_venue_slice_second_clock_running_run.spec`: runs that rule from one start, the second venue's clock running.
- `MetaVifi_venue_status_reads.spec`: a stale or silent venue reads its watermark, zero if empty; a fresh one its value.
