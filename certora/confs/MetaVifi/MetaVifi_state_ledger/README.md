Run settings: the core's float, USDC cover, headroom and token invariants, by function.

Files:
- `valid_state_custody_gap_add_liquidity.conf`: MV-VS-02a at addLiquidity alone.
- `valid_state_custody_gap_others.conf`: MV-VS-02a at every function without a file of its own.
- `valid_state_custody_gap_payers.conf`: MV-VS-02a at the four payer functions.
- `valid_state_custody_gap_swaps.conf`: MV-VS-02a at the two swaps.
- `valid_state_ledger.conf`: the ledger invariants.
- `valid_state_ledger_contraction.conf`: the ledger invariants, at a contraction.
- `valid_state_ledger_custody_add_liquidity.conf`: the custody slack at addLiquidity alone.
- `valid_state_ledger_custody_claim_fiat.conf`: the custody slack at claimFiat alone.
- `valid_state_ledger_custody_claim_rent.conf`: the custody slack at claimRent alone.
- `valid_state_ledger_custody_collect_manager_fee.conf`: the custody slack at collectManagerFee alone.
- `valid_state_ledger_custody_contraction.conf`: the custody slack at the contraction alone.
- `valid_state_ledger_custody_delist_adapter.conf`: the custody slack at delistAdapter alone.
- `valid_state_ledger_custody_draw_float.conf`: the custody slack at drawFloat alone.
- `valid_state_ledger_custody_others.conf`: the custody slack at every other function.
- `valid_state_ledger_expansion.conf`: the ledger invariants, at an expansion.
- `valid_state_ledger_expansion_bracket.conf`: the parked fiat invariant at an expansion, mulDiv bracketed by products.
- `valid_state_ledger_expansion_bracket_others.conf`: six more ledger invariants at an expansion, mulDiv bracketed by
  products.
- `valid_state_ledger_expansion_bracket_reach.conf`: an expansion returns from the parked fiat step's start, mulDiv
  bracketed by products.
- `valid_state_ledger_vault_views.conf`: the ledger invariants, the vault's views answered free, without the set-once
  setters.
