The two-currency rules at the mark and termination calls.

Files:
- `MetaVifi_currency_pair_mark_termination_custody_raise_reach.spec`: with two closed currencies, a raise can cut what
  one owes.
- `MetaVifi_currency_pair_mark_termination_custody_run.spec`: the USDC cover at the raise and the two terminations, the
  mark's float bounded.
- `MetaVifi_currency_pair_mark_termination_doors_reach.spec`: each mark and termination external function returns from
  the registered pair state.
- `MetaVifi_currency_pair_mark_termination_ledger_open_doors_run.spec`: runs six pair ledger invariants, one mark
  function per run.
- `MetaVifi_currency_pair_mark_termination_run.spec`: the pair invariants at the mark and termination calls; the USDC
  cover leaves out writeDown and markYield.
- `MetaVifi_currency_pair_valid_state_termination_vault_views_run.spec`: the five termination invariants, the vault's
  views answered free and the setters out.
