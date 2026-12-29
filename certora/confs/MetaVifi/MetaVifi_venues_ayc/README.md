Run settings: a venue's cap and read, and a raise that writes a loss down across venues.

Files:
- `ayc_cap_slice_late_relay_point.conf`: the sUSDS venue read before and after its price passes 30 days, from one real
  start.
- `ayc_cap_slice_order_watermarks_both_empty_shares_admitted.conf`: the raise's one-unit order bound over two empty
  venues, venues as listed.
- `ayc_cap_slice_order_watermarks_empty_shares_admitted.conf`: the raise's one-unit order bound beside an empty venue,
  venues as listed.
- `ayc_cap_slice_order_watermarks_trusted.conf`: the raise's watermark step under both orders through an empty venue.
- `ayc_cap_slice_order_watermarks_trusted_admitted.conf`: the raise's watermark step under both orders through an empty
  venue, venues as listed.
- `ayc_cap_slice_order_watermarks_trusted_shares_admitted.conf`: the trusted raise's one-unit order bound given the two
  shares' bound, venues as listed.
- `ayc_cap_slice_order_watermarks_untrusted_admitted.conf`: a raise beside a nonempty untrusted venue under both orders,
  venues as listed.
- `ayc_cap_slice_raise_pro_rata.conf`: a raise cuts each of two trusted venues by its share of the loss, within one
  unit.
- `ayc_cap_slice_raise_pro_rata_admitted.conf`: a raise lowers each trusted venue by its share, venues as listed.
- `ayc_cap_slice_raise_pro_rata_reach.conf`: a raise over two trusted venues completes and lowers both.
- `ayc_cap_slice_raise_pro_rata_reach_admitted.conf`: a raise over two trusted venues completes, venues as listed.
- `ayc_cap_slice_step_refusal.conf`: a cap step's refusal past the ramp's ceiling or step.
- `ayc_cap_slice_step_refusal_point.conf`: a cap raise past one step refused and a raise of one step made, from one real
  start.
- `ayc_cap_slice_two_lowerings.conf`: a raise's two lowerings in both listing orders, watermarks within two units.
- `ayc_cap_slice_two_lowerings_reach.conf`: a raise's two lowerings, the reach alone from one start, loop bound 2.
- `ayc_cap_slice_two_lowerings_share.conf`: a raise's two lowerings cut each trusted venue by its share, within two
  units.
- `ayc_cap_slice_zero_cap_read.conf`: a zero-cap venue's trusted read clamped to its watermark.
- `ayc_closed_venue_raise_reach.conf`: a cap raise on a closed venue is called and refused.
- `ayc_delist_order_and_sweep.conf`: the other venue's order and a sweep refused with revert data.
- `ayc_delist_silent_sweep.conf`: a sweep failing with no revert data reverts the delisting.
- `ayc_value_sum.conf`: the AYC total as the sum of each venue's read.
- `ayc_value_sum_two_venues.conf`: the AYC total over two listed venues, both read above zero, from one start.
- `venues_ayc_issue_restatements.conf`: a stale venue read against the watermark.
