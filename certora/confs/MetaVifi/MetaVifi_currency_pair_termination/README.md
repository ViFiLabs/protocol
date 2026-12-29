Run settings: the two-currency rules at the mark and termination calls.

Files:
- `currency_pair_mark_termination_custody_raise_reach.conf`: a raise returns where the USDC cover is checked.
- `currency_pair_mark_termination_doors_reach.conf`: each mark and termination function returns from a state with both
  currencies registered.
- `currency_pair_mark_termination_valid_state_ledger.conf`: the ledger invariants.
- `currency_pair_mark_termination_valid_state_ledger_custody_declare_termination.conf`: the custody slack at
  declareTermination alone.
- `currency_pair_mark_termination_valid_state_ledger_custody_enforce_termination.conf`: the custody slack at
  enforceTermination alone.
- `currency_pair_mark_termination_valid_state_ledger_custody_realize_for_loss.conf`: the custody slack at
  realizeForLoss, the assert alone.
- `currency_pair_mark_termination_valid_state_ledger_custody_set_otc_prices.conf`: the custody slack at setOtcPrices
  alone.
- `currency_pair_mark_termination_valid_state_ledger_open_mark_yield.conf`: the ledger invariants, at markYield alone.
- `currency_pair_mark_termination_valid_state_ledger_open_realize_for_loss.conf`: the ledger invariants, at
  realizeForLoss alone.
- `currency_pair_mark_termination_valid_state_termination.conf`: the termination invariants of two currencies, at the
  mark and termination calls.
- `currency_pair_mark_termination_valid_state_termination_assert.conf`: the termination invariants, the assert alone.
- `currency_pair_valid_state_termination.conf`: the termination invariants of two currencies, at every other call.
- `currency_pair_valid_state_termination_contraction.conf`: the termination invariants, at a contraction.
- `currency_pair_valid_state_termination_expansion.conf`: the termination invariants, at an expansion.
- `currency_pair_valid_state_termination_expansion_bracket.conf`: the termination invariants at an expansion, mulDiv
  bracketed.
- `currency_pair_valid_state_termination_vault_views.conf`: the termination invariants, the vault's views answered free,
  without the set-once setters.
