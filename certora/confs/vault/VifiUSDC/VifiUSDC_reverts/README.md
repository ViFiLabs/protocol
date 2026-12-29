Run settings: when a vault call is refused, and when it must go through.

Files:
- `reverts.conf`: when the vault refuses a call: pauses, frozen venues, wrong callers, zero or excess amounts, bad
  settings.
- `reverts_depth_fee_floor.conf`: a fee change under the depth fee floor.
- `reverts_fixed_view.conf`: with an unrecorded loss above the dust, which calls are refused.
- `reverts_price_gate.conf`: the deposit's price gate read at the NAV the call's own mark leaves.
- `reverts_price_gate_mint.conf`: the mint's price gate read at the NAV the call's own mark leaves.
- `reverts_termination_pending.conf`: while a termination waits, which calls are refused, and that each can be.
- `reverts_time_fee_gate.conf`: the deposit's and the mint's price gate after the call's own time fee.
- `reverts_vault_controller.conf`: a redemption request naming the vault itself as controller is refused.
- `reverts_vault_receiver_reach.conf`: a claim, a deposit or a mint to a receiver other than the vault goes through.
- `reverts_withdraw_refusal.conf`: withdraw's refusal with its delivery stubbed to a revert-free stub.
- `reverts_zero_fees.conf`: a fee change within the caps still goes through with any rate set to zero, and its reach.
