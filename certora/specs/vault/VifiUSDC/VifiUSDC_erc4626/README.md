The vault against the ERC-4626 standard: its limits, conversions, payouts and views.

How the limits are read:
- While deposits are open, the deposit and mint limits read unlimited for the zero address too.
- The share token refuses to mint to that address, as OpenZeppelin's own ERC-4626 vault does.

Files:
- `VifiUSDC_erc4626.spec`: the ERC-4626 face: limits at zero under a pause, deposits and mints moving exact amounts,
  conversions, payouts.
- `VifiUSDC_erc4626_convert_to_assets_answers.spec`: the two conversions fail only on ether or an overflow; total assets
  always answer.
- `VifiUSDC_erc4626_max_deposit_answers.spec`: the deposit and mint limit views always answer.
- `VifiUSDC_erc4626_max_deposit_answers_gate_run.spec`: runs the deposit limit rule, its gate answering.
- `VifiUSDC_erc4626_max_fixed_view.spec`: the deposit and mint limits read zero while deposits are closed and unbounded
  while they are open.
- `VifiUSDC_erc4626_max_mint_answers_gate_run.spec`: runs the mint limit rule, its gate answering.
- `VifiUSDC_erc4626_max_unbooked_loss.spec`: the redemption and withdrawal limits while a venue loss is unbooked.
- `VifiUSDC_erc4626_max_vault_receiver.spec`: the deposit and mint limits when the receiver is the vault itself.
