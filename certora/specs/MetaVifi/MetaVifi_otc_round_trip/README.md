A forward and a reverse desk fill across a print in one block.

Files:
- `MetaVifi_otc_slice_round_trip_any_print.spec`: a round trip across any print in one block pays out at most the USDC
  it took.
- `MetaVifi_otc_slice_round_trip_free_quotients_run.spec`: the round trips across a print with the divisions and the
  standing read answered free.
- `MetaVifi_otc_slice_round_trip_print.spec`: a round trip over one print in one block pays out no more USDC than it
  took.
- `MetaVifi_otc_slice_round_trip_print_bound_one.spec`: the round trip across a print, loops run once.
- `MetaVifi_otc_slice_round_trip_print_direction_split_run.spec`: an OTC round trip across one print, the rule and its
  reach once per direction of the print.
- `MetaVifi_otc_slice_round_trip_print_reach_bracket_run.spec`: runs the round trip's premise reach, mulDiv bracketed by
  products.
- `MetaVifi_otc_slice_same_block_trip_point.spec`: the desk sells fiat tokens and buys them all back in one block, from
  one real start.
- `MetaVifi_otc_slice_same_block_trip_point_light.spec`: the desk buys back in one block all the fiat tokens it sold,
  from one real start.
