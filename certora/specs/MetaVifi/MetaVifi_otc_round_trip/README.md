# Round trips across a print

These rules run a forward and a reverse fill across a print in one block. They state that the round trip
pays out no more USDC than it took, and that it can sell back all its FT. Files are listed by name prefix.

- `MetaVifi_otc_slice_round_trip_print*`: a round trip across one print in one block pays out no more USDC than it took and can sell back all its FT.
- `MetaVifi_otc_slice_round_trip_any_print.spec`: with each fill's band clip answered free and one listed currency, a round trip across any print in one block pays out no more USDC than it took.
