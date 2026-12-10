# Variable transitions

These rules state, one book at a time, which of the core's calls may move it and in which direction. They
cover the escrow, rent book, supplies, reservation, float and fixed terms, the claims' books and the
protocol's USDC outflows.

- `MetaVifi_variable_transitions.spec`: apart from swaps, which calls move the escrow, rent book, supplies, reservation, float and fixed terms.
- `MetaVifi_variable_transitions_baseline_run.spec`: runs those rules in the core's scene.
- `MetaVifi_variable_transitions_mark_termination_run.spec`: nine of them at the mark calls.
- `MetaVifi_variable_transitions_contraction_top_up.spec`: a contraction's venue top-up comes from the free float and moves no currency book.
- `MetaVifi_variable_transitions_fiat_claim.spec`: a fiat claim pays the floored quotient from the escrow and burns exactly the fiat it names.
- `MetaVifi_variable_transitions_fiat_claim_books.spec`: a fiat claim lowers its escrow by exactly what it pays and moves no other book.
- `MetaVifi_variable_transitions_fiat_claim_order.spec`: two fiat claims from one state pay each claimant the same in either order, up to one unit.
- `MetaVifi_variable_transitions_hook_calls.spec`: hook mutators are called only on the registered ssAMM hook.
- `MetaVifi_variable_transitions_hub_push_defend.spec`: how a hub push moves the Allocator's remaining defend allowance in its window.
- `MetaVifi_variable_transitions_hub_push_defend_admitted_no_redemption_supply_run.spec`: whether a hub push raises that allowance for a currency with no redemption supply.
- `MetaVifi_variable_transitions_hub_push_defend_admitted_positive_redemption_supply_run.spec`: the same for a currency with a redemption supply.
- `MetaVifi_variable_transitions_legs_run.spec`: who FT and RT are minted to and burned from; no fee book rises; a claim touches no other holder.
- `MetaVifi_variable_transitions_oracle_reads.spec`: no external function but expansion and contraction asks the oracle whether its rate is stale; an expansion can.
- `MetaVifi_variable_transitions_oracle_reads_vault_views_run.spec`: runs both with the reads counted, the vault's views answered free and the set-once setters out.
- `MetaVifi_variable_transitions_oracle_reads_mint.spec`: with the desk off an expansion never asks it, so staleness alone never sets the funding rate to one.
- `MetaVifi_variable_transitions_oracle_reads_mark_termination_run.spec`: the external function rule at the mark calls, reads counted.
- `MetaVifi_variable_transitions_outflows.spec`: the protocol's USDC leaves only by a float draw, a contraction, a claim, a fee, a deposit or a liquidity add whose fiat is USDC.
- `MetaVifi_variable_transitions_post_close_sweep.spec`: whether a sweep after the close lowers the escrow held for the FT it parks.
- `MetaVifi_variable_transitions_post_close_sweep_admitted_run.spec`: the same over the core's admitted start, pool and book.
- `MetaVifi_variable_transitions_rent_claim_books.spec`: a rent claim lowers its rent book by exactly what it pays and moves no other book.
