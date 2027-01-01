The gate that judges each print by the currency's band, budget and age, and serves the rate it accepts.

Bounds:
- Loops run at most 4 times.

Folders:
- `setup/`: the setup of the gate's scene: its base, its premises and its starting points.

Files:
- `OracleGate_properties.spec`: the gate's rates, clocks, windows, bands, budgets, registration and proof requests, and
  who may change them, and the OracleZk pointer.
- `OracleGate_properties_budget_refusal_reach_run.spec`: runs the two reaches of a refusal for the move budget, from a
  start the code leaves.
- `OracleGate_properties_families.spec`: a call the governance does not allow completes only at poke; an allowed caller
  can bind a proof request.
- `OracleGate_properties_fixed_activation.spec`: how poke, rebinds and matured waiting prints move the live print,
  within the band, and when a rate is stale.
- `OracleGate_properties_fixed_band_check.spec`: band and budget setters refuse exactly a wrong caller, a value out of
  range or one crossing the other.
- `OracleGate_properties_fixed_spend.spec`: how the moves spent in a window grow, reset and clear, never past the
  window's move budget.
- `OracleGate_properties_fresh_window_budget_under_the_law.spec`: in a fresh window, with the band within the move
  budget, poke never refuses an in-band print.
- `OracleGate_properties_live_price_empty_store.spec`: when a price goes live against its signed time and its charge,
  from an empty OracleZk.
- `OracleGate_properties_live_price_points.spec`: a price can go live an hour past its age limit, and be charged before
  it is live.
- `OracleGate_properties_pending_order_run.spec`: eight of the gate's rules, under the waiting print's order and the
  band within the budget.
- `OracleGate_properties_poke_print_read.spec`: a poke of a registered currency fails exactly when OracleZk's print read
  fails.
- `OracleGate_properties_print_age_from_registration_run.spec`: runs the rule on a price's allowed age, from NGN's
  registration.
- `OracleGate_properties_rebind_same_print_point.spec`: one price offered before and after a rebind that drops it, and
  one signed later, from the registration.
- `OracleGate_valid_state.spec`: band, budget, ages, window and spent moves stay in bounds; acceptances are dated in
  order.
- `OracleGate_valid_state_band_within_budget.spec`: a currency's band never exceeds its move budget.
- `OracleGate_valid_state_fixed_clocks.spec`: waiting prints go live within the age cap plus one delay, and before their
  move window ends unless it has ended.
- `OracleGate_valid_state_fixed_clocks_run.spec`: runs the waiting print's clock invariants, with OracleZk and the
  governance as models.
- `OracleGate_valid_state_pending_order.spec`: a waiting print is signed after the live and dropped ones, due after it went live,
  held only for registered currencies.
- `OracleGate_valid_state_pending_row_run.spec`: runs the waiting print's invariants.
- `OracleGate_valid_state_run.spec`: runs the gate's invariants, with OracleZk and the governance as models.
