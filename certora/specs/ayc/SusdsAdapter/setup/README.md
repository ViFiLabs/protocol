The setup of the sUSDS adapter's scene: PSM3 and its rate provider as models, premises and helpers.

Files:
- `SusdsAdapter_base.spec`: the adapter's base: its constants and bounds, and the deployment's USDC, sUSDS and PSM3.
- `SusdsAdapter_definitions.spec`: the SusdsAdapter valid state spec's helpers.
- `SusdsAdapter_price_time_definitions.spec`: when Sky's rate was last relayed, as the rate provider answers it.
- `SusdsAdapter_properties_capacity_definitions.spec`: the terms under which PSM3 can sell sUSDS for the whole amount
  the core asks.
- `SusdsAdapter_properties_definitions.spec`: the SusdsAdapter properties spec's helpers.
- `SusdsAdapter_properties_friction_uncapped_definitions.spec`: the sUSDS venue's whole value, uncapped.
- `SusdsAdapter_properties_rate_above_bound_definitions.spec`: puts the model's own records back between two runs from
  one saved state.
- `SusdsAdapter_properties_rate_ceiling_point_definitions.spec`: one sUSDS venue above its gain ceiling, and the core's
  pull of the whole value it counts.
- `SusdsAdapter_properties_rate_definitions.spec`: the setup of the sUSDS rate properties.
- `SusdsAdapter_properties_rate_fund_fallback_definitions.spec`: the setup of the core's first ask of the sUSDS venue
  and of its fallback.
- `SusdsAdapter_properties_rate_reverts_definitions.spec`: the setup of the sUSDS reverts at one PSM3 rate.
- `SusdsAdapter_properties_rate_reverts_floor_definitions.spec`: one sUSDS venue once Sky's rate has passed the
  adapter's premium bound, and the core its caller.
- `SusdsAdapter_properties_rate_sweep_definitions.spec`: the setup of the sUSDS sweep at one PSM3 rate.
- `SusdsAdapter_properties_rate_whole_pull_bound_definitions.spec`: the setup of the whole-pull property within the
  adapter's premium bound.
- `SusdsAdapter_properties_rate_whole_pull_definitions.spec`: the setup of the whole-pull properties at one PSM3 rate.
- `SusdsAdapter_solo.spec`: SusdsAdapter with PSM3, its rate provider and its core as models; no other scene compiles
  this adapter.
- `SusdsAdapter_solo_rate.spec`: SusdsAdapter with PSM3 priced at one conversion rate per block, its rate provider and
  its core as models.
- `SusdsAdapter_valid_state_run_definitions.spec`: the SusdsAdapter valid state run spec's methods entries.
