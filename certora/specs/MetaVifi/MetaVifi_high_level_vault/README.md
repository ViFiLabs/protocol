The vault's calls into the core: fees, payouts, a Curator's defend and the liquidity report.

Files:
- `MetaVifi_high_level_custody_exact_ask.spec`: a payout paid exactly writes off no watermark and keeps the custody
  slack.
- `MetaVifi_high_level_custody_exact_ask_draw_run.spec`: runs the custody slack rule from one start, a float draw one
  venue pays exactly.
- `MetaVifi_high_level_parked_redemption_doors.spec`: which calls may lower the parked RT.
- `MetaVifi_high_level_vault_issue_restatements.spec`: the vault report's backing while a loss is unbooked.
- `MetaVifi_high_level_vault_liquidity_backing.spec`: the reservation the float holds, and the fee split with live
  shares.
- `MetaVifi_high_level_vault_liquidity_dust.spec`: the vault liquidity report with the rounding dust.
- `MetaVifi_high_level_vault_pending_loss_point.spec`: what the liquidity report says while a marked loss stays pending,
  from one real start.
