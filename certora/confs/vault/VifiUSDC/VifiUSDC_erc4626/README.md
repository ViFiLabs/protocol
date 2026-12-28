Run settings: the vault against the ERC-4626 standard: its limits, conversions, payouts and views.

Files:
- `erc4626.conf`: the ERC-4626 face: limits at zero under a pause, deposits and mints moving exact amounts, conversions,
  payouts.
- `erc4626_convert_to_assets_answers.conf`: conversions fail only on ether or an overflow, one rule per overflow cause,
  total assets.
- `erc4626_max_deposit_answers.conf`: the deposit and mint limit views always answer.
- `erc4626_max_deposit_answers_gate.conf`: the deposit limit always answers, the core's termination gate read.
- `erc4626_max_fixed_view.conf`: the deposit and mint limits on the core's views and termination gate.
- `erc4626_max_mint_answers_gate.conf`: the mint limit always answers, the core's termination gate read.
- `erc4626_max_unbooked_loss.conf`: the redemption and withdrawal limits while a venue loss is unbooked.
- `erc4626_max_vault_receiver.conf`: the deposit and mint limits when the vault itself is the receiver.
