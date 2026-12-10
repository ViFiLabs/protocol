# Venue caps and raises

These rules run the venue cap slice: a trusted or silent read of a venue, a cap step, and a raise that writes a
loss down across venues. They state whether the listing order of two venues changes which watermarks a raise
lowers, and whether each venue bears its share. Files are listed by name prefix.

- `MetaVifi_ayc_cap_slice.spec`: a trusted read of a zero-cap venue gives at most its watermark; a cap step refuses a raise past the ramp.
- `MetaVifi_ayc_cap_slice_order_watermarks.spec`: whether a raise lowers the same watermarks whatever the listing order of two venues.
- `MetaVifi_ayc_cap_slice_order_watermarks_trusted.spec`: for each pair of venue reads (trusted, empty, untrusted not empty), a raise's watermarks stay within one unit across orders.
- `MetaVifi_ayc_cap_slice_order_watermarks_trusted_admitted_run.spec`: the same rules over the order slice's admitted start; a reach there shows the orders can differ.
- `MetaVifi_ayc_cap_slice_raise_pro_rata.spec`: whether a raise lowers each of two trusted venues by its share of the loss, within one unit.
- `MetaVifi_ayc_cap_slice_raise_pro_rata_admitted_run.spec`: the same share bound over the order slice's admitted start.
- `MetaVifi_ayc_cap_slice_silent_read.spec`: whether a silent venue counts at the value of its last trusted read.
- `MetaVifi_ayc_cap_slice_silent_read_admitted_run.spec`: the same over the cap slice's admitted start.
