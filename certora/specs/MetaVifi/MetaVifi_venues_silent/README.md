# Silent venues

A venue that does not answer a mark's value or price-time read is silent. A silent venue whose principal reads zero
counts at zero; these rules state what a mark does to a silent venue's watermark and freeze clock otherwise.

- `MetaVifi_venue_slice_second_clock.spec`: a mark that reads the second venue trusted clears its freeze clock.
- `MetaVifi_venue_status_reads.spec`: a stale or silent venue reads its watermark, zero if empty; a fresh one its value.
