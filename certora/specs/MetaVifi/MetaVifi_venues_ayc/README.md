A venue's cap and read, and a raise that writes a loss down across venues.

Files:
- `MetaVifi_ayc_cap_slice.spec`: a trusted read of a zero-cap venue gives at most its watermark; a cap step refuses a
  raise past the ramp.
- `MetaVifi_ayc_cap_slice_late_relay_point.spec`: the sUSDS venue read before and after its price goes stale.
- `MetaVifi_ayc_cap_slice_order_watermarks_trusted.spec`: listing order and a raise's watermarks.
- `MetaVifi_ayc_cap_slice_order_watermarks_trusted_admitted_run.spec`: runs the trusted-read order rules from a start as
  the venues' listing leaves it.
- `MetaVifi_ayc_cap_slice_raise_pro_rata.spec`: whether a raise lowers each of two trusted venues by its share of the
  loss, within one unit.
- `MetaVifi_ayc_cap_slice_raise_pro_rata_admitted_run.spec`: runs the rule on a raise's shares of two trusted venues,
  venues as listed.
- `MetaVifi_ayc_cap_slice_raise_pro_rata_reach.spec`: whether a raise over two trusted venues can complete and lower
  both.
- `MetaVifi_ayc_cap_slice_raise_pro_rata_reach_admitted_run.spec`: runs the raise's reach over the AYC cap order slice's
  start as the code leaves it.
- `MetaVifi_ayc_cap_slice_step_refusal_point.spec`: from one start, a cap raise past one step is refused and a raise of
  one step passes.
- `MetaVifi_ayc_cap_slice_two_lowerings.spec`: the listing order over a raise's two watermark cuts, realized amount and
  write-off.
- `MetaVifi_ayc_cap_slice_two_lowerings_reach_run.spec`: runs the reach of a raise's two cuts, from two venues that each
  lost a tenth.
- `MetaVifi_ayc_cap_slice_two_lowerings_share.spec`: a raise's two cuts take from each trusted venue its share of the
  loss, within two units.
- `MetaVifi_ayc_closed_venue_raise_reach.spec`: on the core's revert scene, a cap raise on a closed venue is called and
  refused.
- `MetaVifi_ayc_delist_order_and_sweep.spec`: a delisting leaves the other venue at the list's head; it can complete
  past a sweep refused with revert data.
- `MetaVifi_ayc_delist_silent_sweep.spec`: with the stand-in copy whose sweep refusal carries no data, a delisting
  reverts when its sweep fails that way.
- `MetaVifi_ayc_value_sum.spec`: with both venues listed, the AYC total is the sum of each venue's read.
- `MetaVifi_ayc_value_sum_two_venues_run.spec`: runs that rule from one start, both venues read above zero.
- `MetaVifi_venues_ayc_issue_restatements.spec`: a venue that goes silent after a trusted read counts at its watermark.
