When a vault call is refused, and when it must go through.

How reverts are read:
- Revert rules: breaking a condition makes the call revert.
- Liveness rules: with all conditions met, the call does not revert.

Files:
- `VifiUSDC_reverts.spec`: when the vault refuses a call: pauses, frozen venues, wrong callers, zero or excess amounts,
  bad settings.
- `VifiUSDC_reverts_depth_fee_floor.spec`: when a fee change is refused under the depth fee floor.
- `VifiUSDC_reverts_fixed_view.spec`: while a loss above the dust waits to be recorded, pricing, deposits and mints are
  refused.
- `VifiUSDC_reverts_price_gate.spec`: a deposit is refused once the valuation leaves holders no equity over the vault's
  debts and fees.
- `VifiUSDC_reverts_price_gate_mint.spec`: a mint is refused once the valuation leaves holders no equity over the
  vault's debts and fees.
- `VifiUSDC_reverts_termination_pending.spec`: while a termination is pending, pricing, deposits and mints are refused.
- `VifiUSDC_reverts_time_fee_gate.spec`: with shares live, a deposit or a mint is refused once the time fee takes all
  equity.
- `VifiUSDC_reverts_vault_controller.spec`: a redemption request with the vault as its controller is refused.
- `VifiUSDC_reverts_vault_receiver_reach.spec`: a claim, a deposit or a mint naming a receiver other than the vault can
  go through.
- `VifiUSDC_reverts_withdraw_refusal_run.spec`: runs withdraw's refusal rule, its delivery stubbed to never revert and
  write nothing.
- `VifiUSDC_reverts_zero_fees.spec`: after a time-fee change, a second change from the same state can go through.
