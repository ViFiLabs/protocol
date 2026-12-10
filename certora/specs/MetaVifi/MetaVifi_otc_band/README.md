# The OTC desk's band

These rules show what the desk's band on nav can do to a fill. Each is a reach: a fill can end off the nav,
be clipped, or read an exit whose root reverts, and each is looked for again at the lowest desk fee.

- `MetaVifi_otc_slice_band_nav_after.spec`: a forward fill within 5 bps of the nav it read can end more than 5 bps off the nav after it.
- `MetaVifi_otc_slice_band_nav_after_lowest_fee_run.spec`: the same reach, its witness looked for at the lowest desk fee creation admits.
- `MetaVifi_otc_slice_band_reaches.spec`: the band on nav() can clip a forward fill.
- `MetaVifi_otc_slice_band_reaches_lowest_fee_run.spec`: the same reach, its witness looked for at the lowest desk fee creation admits.
- `MetaVifi_otc_slice_band_root.spec`: a fill can read an exit on which the root reverts.
- `MetaVifi_otc_slice_band_root_lowest_fee_run.spec`: the same reach, its witness looked for at the lowest desk fee creation admits.
