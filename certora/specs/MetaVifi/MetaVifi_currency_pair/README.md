The core's invariants and transitions with two currencies registered, stated for each of the two.

Files:
- `MetaVifi_currency_pair_pull_from_hub.spec`: a pull lowers its own currency's hub by the amount and leaves another's,
  on the core with no setup.
- `MetaVifi_currency_pair_state_transitions.spec`: the pair scene, two registered currencies, one pinned.
- `MetaVifi_currency_pair_valid_state.spec`: float, USDC cover, escrow, RT placement and termination invariants, for
  each currency.
- `MetaVifi_currency_pair_valid_state_baseline_run.spec`: runs the pair's invariants in the core's scene with two
  currencies.
- `MetaVifi_currency_pair_valid_state_custody_add_liquidity_run.spec`: the USDC cover at addLiquidity, from a start that
  holds the fiat the keeper sends first.
- `MetaVifi_currency_pair_valid_state_custody_delist_adapter_run.spec`: the USDC cover at delistAdapter, from a start
  whose rounding reserve is unspent.
- `MetaVifi_currency_pair_valid_state_custody_payers_run.spec`: the USDC cover at the five payers, their venues paying
  exactly the ask, in one step.
- `MetaVifi_currency_pair_valid_state_expansion_bracket_run.spec`: runs the pair's invariants at an expansion, mulDiv
  bracketed by its two products.
- `MetaVifi_currency_pair_valid_state_hub_moves_run.spec`: runs two pair invariants at the hub moves.
- `MetaVifi_currency_pair_valid_state_ledger_open_doors_run.spec`: three RT placement invariants, one external function
  per run.
- `MetaVifi_currency_pair_valid_state_ledger_vault_views_run.spec`: runs three pair ledger invariants, the vault's views
  free.
- `MetaVifi_currency_pair_variable_transitions.spec`: swaps and termination aside, a call for one currency leaves
  another's dollar books unmoved.
- `MetaVifi_currency_pair_variable_transitions_door_groups.spec`: each call group keeps the other currency's escrow, hub
  and fee books.
- `MetaVifi_currency_pair_venue_loss_restatements.spec`: the pair's function rules with the venue loss on a payout.
- `MetaVifi_currency_pair_venue_loss_restatements_claims_run.spec`: runs the pair's two claims, the venue payout in one
  step.
- `MetaVifi_currency_pair_venue_loss_restatements_depth_run.spec`: runs the pair's two depth functions, two functions a
  run.
- `MetaVifi_currency_pair_venue_loss_restatements_free_desk_run.spec`: runs the pair's swap rule, the desk's answers
  free.
- `MetaVifi_currency_pair_venue_loss_restatements_governance_run.spec`: runs the pair's governance and clock functions,
  five functions a run.
- `MetaVifi_currency_pair_venue_loss_restatements_guarantor_run.spec`: runs the pair's Guarantor functions, claims
  aside, five functions a run.
- `MetaVifi_currency_pair_venue_loss_restatements_hub_run.spec`: runs the pair's hub and headroom functions, four
  functions a run.
