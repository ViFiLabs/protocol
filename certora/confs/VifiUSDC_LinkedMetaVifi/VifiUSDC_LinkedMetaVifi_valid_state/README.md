Run settings: the vault's invariants in the scene where it calls the real core.

Files:
- `valid_state.conf`: the vault's invariants at every vault function but deposit and mint.
- `valid_state_deposit.conf`: the vault's invariants at a deposit.
- `valid_state_epoch_bound.conf`: the open epoch's cutoff bound, every vault function but deposit and mint.
- `valid_state_epoch_bound_deposit.conf`: the open epoch's cutoff bound, at a deposit.
- `valid_state_epoch_bound_mint.conf`: the open epoch's cutoff bound, at a mint.
- `valid_state_epoch_bound_withdraw.conf`: the open epoch's cutoff bound, at a withdrawal.
- `valid_state_mint.conf`: the vault's invariants at a mint.
- `valid_state_reservation.conf`: the core's reservation against the vault's open epochs.
- `valid_state_reservation_deposit.conf`: UM-VS-07 and UM-VS-08 at deposit alone.
- `valid_state_reservation_deposit_obligation.conf`: UM-VS-06 at deposit alone.
- `valid_state_reservation_fulfill_epoch.conf`: UM-VS-08 at fulfillEpoch alone.
- `valid_state_reservation_mint.conf`: UM-VS-06, UM-VS-07 and UM-VS-08 at mint alone.
- `valid_state_reservation_redeem_bracket.conf`: the reservation link at redeem alone, mulDiv bracketed by its products.
- `valid_state_reservation_redeem_bracket_loop1.conf`: the reservation steps at redeem alone, loop bound 1, bracketed.
- `valid_state_reservation_request_redeem.conf`: UM-VS-07 and UM-VS-08 at requestRedeem alone.
- `valid_state_reservation_rest_core.conf`: the core's reservation invariant at the functions without a file of their
  own.
- `valid_state_reservation_rest_delivery.conf`: the delivery invariant at the functions without a file of their own.
- `valid_state_reservation_rest_obligation.conf`: the obligation invariant at the functions without a file of their own.
- `valid_state_reservation_roll_open_epoch.conf`: UM-VS-06 at rollOpenEpoch alone.
- `valid_state_reservation_set_epoch_timing.conf`: UM-VS-08 at setEpochTiming alone.
- `valid_state_reservation_set_fees.conf`: UM-VS-06 at setFees alone.
- `valid_state_reservation_withdraw_bracket.conf`: the reservation link at withdraw alone, mulDiv bracketed by its
  products.
- `valid_state_reservation_withdraw_bracket_loop1.conf`: the reservation steps at withdraw alone, loop bound 1,
  bracketed.
