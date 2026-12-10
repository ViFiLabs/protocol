# Declared and enforced termination

A currency ends by a declared or an enforced termination. These rules state what a declared termination takes and how
its close and exercise move the escrow. Reach rules show marks and an enforced termination running.

- `MetaVifi_mark_termination_run.spec`: the core's invariants at the mark calls.
- `MetaVifi_mark_termination_ledger_open_doors_run.spec`: three of the float and RT placement invariants, one mark function per run.
- `MetaVifi_mark_termination_close_claim.spec`: a declared termination leaves the escrow at most the holders' claim, the pool's removal running as written.
- `MetaVifi_mark_termination_close_claim_parts.spec`: that bound in two parts, the close's clamp of the escrow at the claim and a ceiling claim's product within one rate.
- `MetaVifi_mark_termination_close_claim_reach_point.spec`: the clamp's assert reached at one declare point.
- `MetaVifi_mark_termination_declaration.spec`: a declared termination returns its hub, fee share and released escrow as the vault's take.
- `MetaVifi_mark_termination_declaration_reach.spec`: a declared termination returns from the registered state.
- `MetaVifi_mark_termination_reachability_loss_paused.spec`: a loss realization can complete while paused.
- `MetaVifi_mark_termination_enforce_close_report_reach.spec`: an enforced termination can return with or without the clock's close report.
- `MetaVifi_mark_termination_escalation.spec`: a yield mark that finds a loss its ledgers cannot absorb can escalate into the raise.
- `MetaVifi_mark_termination_reachability_yield_paused.spec`: a yield mark can complete while the protocol and currency are paused.
- `MetaVifi_termination_close_slice.spec`: the close keeps the smaller of the escrow and the holders' claim, rounded up.
- `MetaVifi_termination_close_slice_float.spec`: the close leaves the float plus the escrow, the hub and the fee book unchanged.
- `MetaVifi_termination_exercise_rate.spec`: an exercise at the rate it reads never lowers the protocol rate and lifts it by under one token plus its burn, over the RT left.
- `MetaVifi_termination_exercise_slice.spec`: the exercise pays the hub one escrow dollar per RT burned, rounded down.
