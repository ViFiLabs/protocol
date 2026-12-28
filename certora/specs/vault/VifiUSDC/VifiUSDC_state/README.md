What holds in every reachable state of the vault, what never moves back, and what pricing and paying do.

Files:
- `VifiUSDC_state_transitions.spec`: what pricing, paying and requesting do to an epoch's shares, obligation and claims,
  and when epochs open.
- `VifiUSDC_state_transitions_fee_up.spec`: a newly priced epoch owes its shares at its price, rounded down, less the
  exit fee rounded up.
- `VifiUSDC_valid_state.spec`: vault invariants: escrow, epochs' requests, claims, debts and reserves, fee and timing
  caps, user lists.
- `VifiUSDC_valid_state_epoch_bound.spec`: the open redemption epoch's cutoff is at least one day times its number.
- `VifiUSDC_valid_state_epoch_bound_run.spec`: runs the open epoch's cutoff bound, the core, keeper and governance as
  models.
- `VifiUSDC_valid_state_run.spec`: runs the vault's invariants, core, keeper and governance as models.
- `VifiUSDC_valid_state_solo.spec`: the core's reserve always matches the unpaid funding of the bound vault's priced
  epochs still open for claims.
- `VifiUSDC_variable_transitions.spec`: what never moves back or changes alone: the fee mark, priced epochs, cursors,
  reserves, fees and obligations.
- `VifiUSDC_variable_transitions_closing_release.spec`: a call closing a priced epoch releases its undelivered remainder
  to the core.
- `VifiUSDC_variable_transitions_epoch_cursors.spec`: escrow, supply, closed requests and the settlement cursor move
  only as pricing and funding allow.
- `VifiUSDC_variable_transitions_epoch_writes.spec`: an epoch's price and obligation move only when it is priced, its
  funding only by new reserve in that call.
- `VifiUSDC_variable_transitions_fee_booking.spec`: a fee booking asks the core for the whole queue and keeps only what
  it did not book.
- `VifiUSDC_variable_transitions_fee_rank.spec`: a fee booking books nothing while the settlement epoch is priced and
  short.
- `VifiUSDC_variable_transitions_priced_epoch_fields.spec`: a priced epoch keeps its batch and its two times over every
  call, with its reach.
