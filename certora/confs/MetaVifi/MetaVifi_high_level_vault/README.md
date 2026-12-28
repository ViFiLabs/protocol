Run settings: the vault's calls into the core: fees, payouts, a Curator's defend and the liquidity report.

Files:
- `high_level_custody_exact_ask_claim_fiat.conf`: the custody slack and the watermarks under exact payment, at
  claimFiat.
- `high_level_custody_exact_ask_claim_rent.conf`: the custody slack and the watermarks under exact payment, at
  claimRent.
- `high_level_custody_exact_ask_collect_manager_fee.conf`: the custody slack and the watermarks under exact payment, at
  collectManagerFee.
- `high_level_custody_exact_ask_draw_float.conf`: the custody slack and the watermarks under exact payment, at
  drawFloat.
- `high_level_custody_exact_ask_draw_float_pull.conf`: from one start: the custody slack after a float draw one venue
  pays exactly.
- `high_level_parked_redemption_doors.conf`: which calls may lower the parked redemption tokens.
- `high_level_vault_doors_keep_books_draw_float.conf`: the vault's float draw moves no currency book.
- `high_level_vault_doors_keep_books_manager_fee.conf`: the vault's manager fee moves no currency book.
- `high_level_vault_doors_keep_books_put_float.conf`: the vault's float deposit moves no currency book.
- `high_level_vault_doors_keep_books_release_float.conf`: the vault's reservation release moves no currency book.
- `high_level_vault_doors_keep_books_reserve_float.conf`: the vault's float reservation moves no currency book.
- `high_level_vault_issue_restatements.conf`: the report's backing against the held reservation net of the loss.
- `high_level_vault_liquidity_backing.conf`: the fee split with live shares.
- `high_level_vault_liquidity_dust.conf`: the vault liquidity report with a loss within the rounding dust priced as
  none.
- `high_level_vault_pending_loss_point.conf`: from one start: the liquidity report under a marked loss still pending,
  loops run once.
