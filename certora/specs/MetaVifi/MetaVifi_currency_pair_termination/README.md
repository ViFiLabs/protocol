# Two currencies at the mark and termination calls

These rules run the pair scene, two currencies registered, at the mark and termination calls. They restate
the pair's termination and placement invariants there, one external function per run where a run is split.

- `MetaVifi_currency_pair_valid_state_termination_vault_views_run.spec`: the five termination invariants, the vault's views answered free and the setters out.
- `MetaVifi_currency_pair_mark_termination_run.spec`: the pair invariants at the mark and termination calls.
- `MetaVifi_currency_pair_mark_termination_ledger_open_doors_run.spec`: six of them, one mark external function per run.
- `MetaVifi_currency_pair_mark_termination_doors_reach.spec`: each mark and termination external function returns from the registered pair state.
