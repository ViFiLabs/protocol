# Two currencies side by side

These rules run the core with two currencies registered. They restate the core's invariants for each of the two.

- `MetaVifi_currency_pair_pull_from_hub.spec`: a pull lowers its own currency's hub by the amount and leaves another's, on the core with no setup.
- `MetaVifi_currency_pair_valid_state.spec`: float, USDC cover, escrow, RT placement and termination invariants, for each currency.
- `MetaVifi_currency_pair_valid_state_baseline_run.spec`: runs those invariants in the pair scene.
- `MetaVifi_currency_pair_valid_state_expansion_bracket_run.spec`: the same at the expansion, mulDiv bracketed by its two products.
- `MetaVifi_currency_pair_valid_state_ledger_open_doors_run.spec`: three RT placement invariants, one external function per run.
- `MetaVifi_currency_pair_valid_state_ledger_vault_views_run.spec`: the float, headroom and parked fiat invariants, the vault's views answered free and the set-once setters out.
