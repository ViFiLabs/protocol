Run settings: the gate that judges each print by the currency's band, budget and age, and serves the rate it accepts.

Files:
- `properties.conf`: the gate's rates, clocks, windows, bands, budgets and registration, who may change them, and the OracleZk pointer.
- `properties_budget_refusal_reach.conf`: a refusal for the move budget and a later acceptance, the band within the
  budget and the admitted rates.
- `properties_families.conf`: who may call the gate's governed functions, and that bindProofRequest can go through.
- `properties_fixed_activation.conf`: the activation delay, its live rate and its ordering floor.
- `properties_fixed_band_check.conf`: the band within its budget, a retune's live-rate print.
- `properties_fixed_spend.conf`: the waiting print's charge, its refund and the anchor reset.
- `properties_fresh_window_budget_under_the_law.conf`: a fresh window's in-band print under the setters' law, a reset
  past the band cap.
- `properties_live_price_empty_store.conf`: when a price goes live against its signed time and its charge, from an empty
  OracleZk.
- `properties_live_price_points.conf`: a price can go live an hour past its age limit, and be charged before it is
  live.
- `properties_pending_order.conf`: eight rules on the waiting print and the band within its budget.
- `properties_poke_print_read.conf`: when a poke of a registered currency fails.
- `properties_print_age_from_registration.conf`: a price older than the allowed age is refused, from NGN's registration.
- `properties_rebind_same_print_point.conf`: from one start at the registration: a print a rebind drops is not accepted
  again, and one signed later can be.
- `valid_state.conf`: the gate's invariants, with OracleZk and the governance as models.
- `valid_state_band_within_budget.conf`: the band within the move budget, and an in-band print refused for the budget.
- `valid_state_fixed_clocks.conf`: a waiting print's deadline, its age going live, the window end.
- `valid_state_pending_order.conf`: a waiting print: signed after the live and dropped ones, due after it, never unregistered.
- `valid_state_pending_row.conf`: the waiting print's four invariants.
- `valid_state_unregistered_row.conf`: the empty row of a currency that is not registered.
