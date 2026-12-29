Run settings: what a mark does to the watermark and freeze clock of a venue that does not answer.

Files:
- `venue_slice_fixed_mark_clock.conf`: a mark stamps a silent venue's clock unless its principal reads zero.
- `venue_slice_fixed_silent_second_watermark.conf`: a mark keeps a silent second venue's watermark unless its principal
  reads zero.
- `venue_slice_fixed_silent_second_watermark_emptied.conf`: a mark lowers a silent second venue's watermark, its
  principal zero, from one start.
- `venue_slice_fixed_silent_second_watermark_funded.conf`: a mark keeps a silent second venue's watermark, its
  principal above zero, from one start.
- `venue_slice_fixed_silent_watermark.conf`: a mark keeps a silent venue's watermark unless its principal reads zero.
- `venue_slice_second_clock.conf`: a mark that reads the second venue trusted clears its clock.
- `venue_slice_second_clock_running.conf`: a mark clears the second venue's running clock, from one start.
- `venue_status_reads.conf`: one venue's read: silent at its watermark, empty at zero, fresh at its valuation.
