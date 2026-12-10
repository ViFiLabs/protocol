# The rate gate

OracleGate judges each print it is handed against the currency's band, move budget and age limits, and serves the rate
it accepts. These rules state which prints it accepts or refuses, how its clocks, move windows and spent moves change,
who may register a currency or retune its limits, and when a rate counts as stale.

- `OracleGate_valid_state.spec`: band, budget, ages, window and spent moves stay in bounds; acceptances are dated in order.
- `OracleGate_valid_state_run.spec`: runs those invariants, OracleZk and the governance as models.
- `OracleGate_valid_state_pending_row_run.spec`: a waiting print is signed by its deadline above the floor, and its charge is part of its window's spent moves, clear while nothing waits and never dated past the current window.
- `OracleGate_valid_state_band_within_budget.spec`: a currency's band never exceeds its move budget, and a print can be refused for the move budget in a fresh window.
- `OracleGate_valid_state_fixed_clocks.spec`: waiting prints go live within the age cap plus one delay, and before their move window ends unless it has ended.
- `OracleGate_valid_state_fixed_clocks_run.spec`: runs those clock invariants, OracleZk and the governance as models.
- `OracleGate_valid_state_pending_order.spec`: a waiting print is signed after the live one, due after it went live, held only for registered currencies.
- `OracleGate_properties.spec`: the gate's rates, clocks, windows, bands, budgets, registration and proof requests, and who may change them.
- `OracleGate_properties_pending_order_run.spec`: thirteen of the gate's rules and the budget retune's, under the waiting print's order and the band within the budget.
- `OracleGate_properties_pending_order_design_run.spec`: five of them, the acceptance report, a rejected print, the retune, a fresh window and the budget setter, from admitted rates.
- `OracleGate_properties_budget_refusal_reach_run.spec`: poke can turn down a print past the move budget, and that print can be accepted in a later window, the band within the budget and the rates admitted.
- `OracleGate_properties_families.spec`: a call the governance does not allow completes only at poke; an allowed caller can bind a proof request.
- `OracleGate_properties_band_cap.spec`: a print more than the widest band from the served rate can be accepted by a later poke after a guard retune.
- `OracleGate_properties_band_retune.spec`: a print turned down as outside the band can be accepted by a later poke once a retune widens it.
- `OracleGate_properties_budget_live_rate.spec`: after a move budget retune, poke never turns down a print at the live rate for the budget.
- `OracleGate_properties_budget_retune.spec`: whether, after a move budget retune, poke never turns down a print at the accepted rate for the budget.
- `OracleGate_properties_fresh_window_budget.spec`: in a fresh window poke never refuses an in-band print for the move budget.
- `OracleGate_properties_fresh_window_budget_under_the_law.spec`: the same, with the band within the move budget.
- `OracleGate_properties_fresh_window_budget_fixed_run.spec`: the same with waiting prints in their order, from the fixed row.
- `OracleGate_properties_fixed_activation.spec`: how poke, rebinds and matured waiting prints move the live print, within the band, and when a rate is stale.
- `OracleGate_properties_fixed_band_check.spec`: band and budget setters refuse exactly a wrong caller, a value out of range or one crossing the other.
- `OracleGate_properties_fixed_spend.spec`: how the moves spent in a window grow, reset and clear, never past the window's move budget.
- `OracleGate_properties_reset_anchor_fixed.spec`: the Curator's reset can have the gate serve, fresh, a print with a proof past its served rate's band cap.
