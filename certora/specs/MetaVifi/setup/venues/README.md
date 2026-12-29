The venue scenes: their stand-ins, starting points and helpers.

Files:
- `MetaVifi_ayc_cap_slice_definitions.spec`: the AYC cap slice spec's methods entries and helpers.
- `MetaVifi_ayc_cap_slice_late_relay_point_definitions.spec`: the sUSDS venue on the client's settings, a day after a
  mark.
- `MetaVifi_ayc_cap_slice_order_definitions.spec`: the AYC cap slice's order spec's methods entries and setup.
- `MetaVifi_ayc_cap_slice_raise_pro_rata_reach_admitted_definitions.spec`: the AYC cap order slice's start, as the code
  leaves it.
- `MetaVifi_ayc_cap_slice_read_dispatch.spec`: the AYC cap slice with every read of a venue answered by the venue
  stand-ins.
- `MetaVifi_ayc_cap_slice_step_refusal_point_definitions.spec`: a core with 450,000 USDC and two venues on the client's
  settings, thirty days after both were listed.
- `MetaVifi_ayc_cap_slice_two_lowerings_definitions.spec`: the AYC cap slice's two watermark cuts spec's setup and
  helpers.
- `MetaVifi_ayc_cap_slice_two_lowerings_reach_point_definitions.spec`: two venues on the client's settings, each read a
  tenth below its watermark.
- `MetaVifi_ayc_fund_charged_top_up.spec`: a payout's venue funding in one step, any charge.
- `MetaVifi_ayc_fund_dispatch.spec`: sends the venue calls the prover cannot resolve to the scene's venue stand-ins.
- `MetaVifi_ayc_fund_dispatch_ledger.spec`: AycLib's calls that the prover cannot resolve, caught as in the scenes'
  shared fund dispatch.
- `MetaVifi_ayc_fund_exactly_paid.spec`: a payout's venue funding in one step, from venues that pay exactly their ask.
- `MetaVifi_ayc_fund_exactly_paid_fact_definitions.spec`: what a payout's venue funding leaves behind, stated once.
- `MetaVifi_ayc_value_sum_two_venues_point_definitions.spec`: two venues at the deployment's settings, both read above
  zero.
- `MetaVifi_ayc_venue_admitted_definitions.spec`: listAdapter's constants and its gas-fit sum over n venues.
- `MetaVifi_high_level_deploy_idle_value_definitions.spec`: the deployIdle watermark spec's imports and setup.
- `MetaVifi_high_level_venue_deposit_friction_definitions.spec`: the two stand-ins the conf lists, the only venue code
  in the scene.
- `MetaVifi_one_venue_point_definitions.spec`: an untraded currency and one listed venue, for a deposit that zeroes its
  watermark and a draw it pays exactly.
- `MetaVifi_relist_two_venues_point_definitions.spec`: two listed venues, one closed after it lost all its USDC and one
  never funded.
- `MetaVifi_seed_and_venue_deposit_point_definitions.spec`: the Issuer's seed at its registration, and a venue deposit
  two days later.
- `MetaVifi_venue_delist_dead_venue_example_definitions.spec`: the start of the dead venue's delisting.
- `MetaVifi_venue_delist_two_retirements_dust_definitions.spec`: the starting state of the two retirements' dust rules.
- `MetaVifi_venue_delist_two_retirements_point_definitions.spec`: the one start of the two retirements' point rules.
- `MetaVifi_venue_delist_written_down_admitted_definitions.spec`: the core's registry rows the scene has no ghost for,
  as ghosts bound to its storage.
- `MetaVifi_venue_gas_and_rounding_books.spec`: each venue's gas caps, gain rate cap and rounding record, and the
  registry's rounding totals and pending gain.
- `MetaVifi_venue_gas_caps_admitted_definitions.spec`: a listed venue's gas caps as the listing and cap functions admit
  them.
- `MetaVifi_venue_limit_definitions.spec`: the contract alias and the venue limit of the listing limit rules, with no
  cap on the list's length.
- `MetaVifi_venue_loss_past_float.spec`: the venue loss of a call's pulls, and the part of it the free float does not
  cover.
- `MetaVifi_venue_slice_covered_mark_credit_definitions.spec`: the covered mark's books kept as one total.
- `MetaVifi_venue_slice_definitions.spec`: the venue slice spec's methods entries and helpers.
- `MetaVifi_venue_slice_emptied_venue_start_definitions.spec`: the emptied-venue example at real addresses, on a real
  day and with the rest of each listing: the state once the payout has left the core.
- `MetaVifi_venue_slice_fixed_definitions.spec`: the setup and reads of the venue scene's payout and silent venue rules.
- `MetaVifi_venue_slice_fund_pocket_whole_value_definitions.spec`: the setup of the payout paid from a venue's whole
  value.
- `MetaVifi_venue_slice_inside_a_sale_definitions.spec`: the start of one payout inside a sale, its books lowered.
- `MetaVifi_venue_slice_mark_backing_definitions.spec`: the venue slice's mark backing spec's setup.
- `MetaVifi_venue_slice_mark_backing_point_definitions.spec`: two venues before a mark, one silent and one read below
  its watermark, all still backed.
- `MetaVifi_venue_slice_mark_clock_definitions.spec`: the venue slice's freeze clock, mirrored.
- `MetaVifi_venue_slice_mark_empty_definitions.spec`: whether a venue slice stand-in reads empty.
- `MetaVifi_venue_slice_mark_parts_definitions.spec`: the venue slice's mark parts spec's setup.
- `MetaVifi_venue_slice_mark_principal_definitions.spec`: whether a venue slice stand-in's principal reads zero.
- `MetaVifi_venue_slice_mark_principal_dispatch.spec`: the mark's own principal read of a venue.
- `MetaVifi_venue_slice_mark_two_venues_point_definitions.spec`: two venues and one currency before a mark, at the
  deployment's settings.
- `MetaVifi_venue_slice_payable_definitions.spec`: the methods entries and helpers of the venue slice's payable scene,
  which its spec imports.
- `MetaVifi_venue_slice_payable_zero_reports_definitions.spec`: the start of the example where two venues can pay a
  payout only together.
- `MetaVifi_venue_slice_payout_examples_definitions.spec`: the listings, books and first venue's answers of the venue
  slice's payout examples.
- `MetaVifi_venue_slice_pull_gain_admitted_definitions.spec`: the venue slice's registry rows as ghosts bound to the
  harness's storage.
- `MetaVifi_venue_slice_pulled_gain_start_definitions.spec`: the sale whose payout takes more from the first venue than
  its watermark, and its last step, the USDC paid to the seller.
- `MetaVifi_venue_slice_second_clock_definitions.spec`: the second venue's clock spec's setup: the mark parts setup and
  the second read.
- `MetaVifi_venue_slice_second_venue_back_start_definitions.spec`: two funded vaults, the second answering again a day
  after a mark found it silent.
- `MetaVifi_venue_slice_short_withdrawal_definitions.spec`: the start of the example where the first venue's withdrawal
  answers no data.
- `MetaVifi_venue_slice_silent_venue_start_definitions.spec`: MV-RC-13's start: the first venue silent with its
  principal in it, the second one down 1,000 USDC.
- `MetaVifi_venue_status_definitions.spec`: the venue status spec's methods entries and helpers.
- `MetaVifi_venue_status_read_dispatch.spec`: the venue status scene with every read of a venue answered by the venue
  stand-ins.
- `MetaVifi_venue_status_reads_definitions.spec`: the venue status reads spec's setup.
- `MetaVifi_venues_write_down_example_definitions.spec`: the start of the write-down that needs no raise: one venue
  silent for six days, on the core's list.
- `MetaVifi_venues_write_down_raise_keeps_watermarks_definitions.spec`: the write-down's lighter scene for its written
  value.
- `MetaVifi_venues_write_down_raise_stand_in_definitions.spec`: the write-down's lighter scene: the raise it may end in
  answered by a recorder of its entry.
- `MetaVifi_venues_write_down_trusted_read_raise_stand_in_definitions.spec`: the core's low-level venue read answered by
  the two venue stand-ins.
