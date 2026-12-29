What the desk's band on nav can do to a fill.

Files:
- `MetaVifi_otc_slice_band_nav_after.spec`: a forward fill within 5 bps of the nav it read can end more than 5 bps off
  the nav after it.
- `MetaVifi_otc_slice_band_nav_after_lowest_fee_run.spec`: runs the reach of a fill that ends off the nav, at the lowest
  desk fee.
- `MetaVifi_otc_slice_band_reaches.spec`: the band on nav() can clip a forward fill.
- `MetaVifi_otc_slice_band_reaches_lowest_fee_run.spec`: runs the reach of a fill the band clips, at the lowest desk
  fee.
