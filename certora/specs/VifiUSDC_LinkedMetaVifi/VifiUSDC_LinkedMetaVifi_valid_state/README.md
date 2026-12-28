The vault's invariants in the scene where it calls the real core.

Files:
- `VifiUSDC_LinkedMetaVifi_valid_state.spec`: the vault's invariants brought into the joint scene, no rule of its own.
- `VifiUSDC_LinkedMetaVifi_valid_state_epoch_bound_run.spec`: linked to the core, the open epoch's cutoff is at least
  one day times its number.
- `VifiUSDC_LinkedMetaVifi_valid_state_reservation.spec`: the bound vault owes what open epochs owe, and its reserves
  match the core's.
- `VifiUSDC_LinkedMetaVifi_valid_state_reservation_bracket_run.spec`: runs the reservation link at redeem and withdraw,
  mulDiv bracketed.
- `VifiUSDC_LinkedMetaVifi_valid_state_run.spec`: runs the vault's invariants, the joint setup in every preserved block.
