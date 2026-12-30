The core's storage, its neighbours' models, the layers its scenes choose from, and shared helpers.

Files:
- `MetaVifi_access_control_definitions.spec`: the access control spec's helpers.
- `MetaVifi_admitted_start_definitions.spec`: the core scene's start, as the code leaves it.
- `MetaVifi_baseline_cuts.spec`: the baseline scene's five cuts.
- `MetaVifi_cvl.spec`: the core as a model, for the scenes that call it without running it.
- `MetaVifi_cw3.spec`: single currency floor: AirlockLib's pool functions and WaterfallLib modelled, the other libraries
  real.
- `MetaVifi_cw3_bounded_mark.spec`: single currency floor, the mark's float bounded.
- `MetaVifi_cw3_multi.spec`: two currency floor: AirlockLib and WaterfallLib by their keyed models, the other libraries
  real.
- `MetaVifi_cw3_multi_bounded_mark.spec`: two currency floor, the mark's float bounded.
- `MetaVifi_cw3_multi_partial.spec`: the two currency floor, with AirlockLib's hub and headroom functions run as code.
- `MetaVifi_cw3_swapcut1.spec`: a scene layer: the single floor plus the OtcLib block, so the swap legs run VARQLib as
  code with no OTC fill body.
- `MetaVifi_cw3_swapcut2.spec`: a scene layer: the imported layer plus the AycLib and TerminationLib blocks.
- `MetaVifi_cw3_swapcut3.spec`: a scene layer: the imported layer plus the VARQLib block, so the swap legs write nothing
  and answer free values.
- `MetaVifi_deployment_bounds.spec`: the configuration a currency's registration writes, each value at what its writer
  admits.
- `MetaVifi_high_level_definitions.spec`: the high level spec's definitions.
- `MetaVifi_hub_push_defend_definitions.spec`: what the Allocator may still spend from the hub in its window, over the
  core without the airlock and swap models.
- `MetaVifi_hub_push_spent_cap_point_definitions.spec`: NGN an hour after the Allocator spent its daily defend cap, with
  5,000 USDC left in the hub.
- `MetaVifi_just_deployed_core_definitions.spec`: the core as its constructor leaves it, and two calls to one of its
  binders.
- `MetaVifi_neighbours.spec`: the neighbour models of every solo MetaVifi scene: rate source, ssAMM hook, venues,
  PoolManager, governance.
- `MetaVifi_neighbours_baseline.spec`: the neighbours only the baseline's swap and registration functions reach: the
  VARQ hook, the payer, the factory.
- `MetaVifi_one_call_cuts.spec`: the core's calls that no rule on one single call makes.
- `MetaVifi_reachability_cuts.spec`: the baseline scene's five cuts for its reachability rules, as methods entries,
  which its reachability spec imports.
- `MetaVifi_real_registration_definitions.spec`: the fields a real registration sets, one function per group.
- `MetaVifi_real_unread_limits_definitions.spec`: the deployment's limits that a trade never uses, and
  the core's own addresses.
- `MetaVifi_real_whole_start_definitions.spec`: every real fiat holder, the unread limits and an empty venue list, in
  one call.
- `MetaVifi_real_whole_start_no_factory_definitions.spec`: the same call for the scenes that have no factory model.
- `MetaVifi_registered_yesterday_definitions.spec`: NGN a day after its registration, nobody having traded, in a vault of
  two deposits.
- `MetaVifi_reverts_definitions.spec`: the reverts specs' helpers, and the named conditions several files read.
- `MetaVifi_solo.spec`: the neighbours of the baseline: its one currency's neighbours as models, from the scalar
  mirrors.
- `MetaVifi_storage.spec`: mirrors of the core's storage, slot by slot.
- `MetaVifi_upgrade_surface.spec`: the proxied core's upgrade entries, removed from the scenes of `MetaVifiHarness`.
- `MetaVifi_valid_state_custody_gap_definitions.spec`: the custody gap spec's definitions.
- `MetaVifi_vault_views_nondet.spec`: the vault's two views the core reads in `AirlockLib.checkDepthWindow`, answered free.
- `MetaVifi_whole_reserved_float_example_definitions.spec`: the start of the example where one claim draws the whole
  float.
