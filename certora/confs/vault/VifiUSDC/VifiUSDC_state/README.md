Run settings: what holds in every reachable state of the vault, what never moves back, and what pricing and paying do.

Files:
- `state_transitions.conf`: what pricing, paying and requesting do to an epoch's shares, obligation and claims, and when
  epochs open.
- `state_transitions_epoch_grid.conf`: a new epoch's cutoff and eligibility.
- `state_transitions_fee_up.conf`: a priced epoch's obligation less the exit fee rounded up.
- `state_transitions_zero_obligation.conf`: an epoch priced owing nothing.
- `valid_state.conf`: runs the vault's invariants, core, keeper and governance as models.
- `valid_state_epoch_bound.conf`: the open epoch's cutoff at least one day per epoch number.
- `variable_transitions.conf`: what never moves back or changes alone: the fee mark, priced epochs, cursors, reserves,
  fees and obligations.
- `variable_transitions_closing_release.conf`: the release a closing call makes to the core.
- `variable_transitions_epoch_cursors.conf`: the escrow, the share supply, a closed batch and the settlement step.
- `variable_transitions_epoch_writes.conf`: where an epoch's price, obligation and paid are written.
- `variable_transitions_fee_booking.conf`: what a fee booking asks of the core and keeps queued.
- `variable_transitions_fee_rank.conf`: a fee booking ranked behind a short settlement epoch.
- `variable_transitions_priced_epoch_fields.conf`: a priced epoch keeps its batch and its two times, with its reach.
- `variable_transitions_settlement_funding.conf`: the one epoch a call funds.
- `variable_transitions_usdc_held.conf`: the USDC the vault holds.
- `variable_transitions_zero_fee_rates.conf`: no fee at zero rates.
