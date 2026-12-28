Funding, pricing, deposits, mints and claims across the vault and the core.

Files:
- `VifiUSDC_LinkedMetaVifi_close_share_price_close.spec`: the share price after a close that follows an epoch's pricing.
- `VifiUSDC_LinkedMetaVifi_close_share_price_point.spec`: the reach of a close that follows an epoch's pricing.
- `VifiUSDC_LinkedMetaVifi_close_share_price_point_checks.spec`: the core's answers to the vault's checks before a
  price.
- `VifiUSDC_LinkedMetaVifi_close_share_price_point_light_run.spec`: the share price reach, the vault's checks and the
  close's mark and pull answered.
- `VifiUSDC_LinkedMetaVifi_close_share_price_pricing.spec`: what pricing an epoch leaves in the vault and the core.
- `VifiUSDC_LinkedMetaVifi_properties.spec`: funding and pricing reserve what the vault records paid, fees reach the
  manager, and claims can fall short.
- `VifiUSDC_LinkedMetaVifi_properties_capacity_venue_point.spec`: the whole announced claim while the reserved dollar
  sits in a venue that cannot pay now.
- `VifiUSDC_LinkedMetaVifi_properties_capacity_views.spec`: whole announced claims go through; deposits and mints
  refuse a zero receiver or no equity.
- `VifiUSDC_LinkedMetaVifi_properties_capacity_views_fee_up.spec`: under named conditions, a deposit or mint at its
  limit, its fee rounded up, succeeds.
- `VifiUSDC_LinkedMetaVifi_properties_capacity_views_fee_up_one_venue_answer_run.spec`: runs a deposit and a mint under
  an open limit.
- `VifiUSDC_LinkedMetaVifi_properties_capacity_views_points.spec`: in one chosen state, open limits take a funded
  deposit and a mint.
- `VifiUSDC_LinkedMetaVifi_properties_capacity_views_reach.spec`: a deposit, a mint and whole announced claims can
  complete.
- `VifiUSDC_LinkedMetaVifi_properties_capacity_views_zero_receiver_run.spec`: runs a deposit to the zero address, each
  stable pool answering from its books.
- `VifiUSDC_LinkedMetaVifi_properties_claim_cover.spec`: with a loss unrecorded, no redemption or unit of rounding
  empties another's claim, and some can stay.
- `VifiUSDC_LinkedMetaVifi_properties_claim_cover_bracket_run.spec`: runs the claim cover rules, mulDiv bracketed.
- `VifiUSDC_LinkedMetaVifi_properties_claim_paid_short_run.spec`: runs the claim paid short by a venue's rounding, from
  one real start.
- `VifiUSDC_LinkedMetaVifi_properties_deposit.spec`: at a set valuation, deposits and mints add exactly their amount to
  core cash and fees, none to the vault.
- `VifiUSDC_LinkedMetaVifi_properties_deposit_first_dollar_run.spec`: runs what a deposit and a mint bring the core,
  from one real start.
- `VifiUSDC_LinkedMetaVifi_properties_deposit_inside_an_operation_run.spec`: runs a deposit's and a mint's refusal
  inside a running operation, from one real start.
- `VifiUSDC_LinkedMetaVifi_properties_deposit_point.spec`: in one chosen state, a deposit can move the core's cash
  through the core's own code.
- `VifiUSDC_LinkedMetaVifi_properties_families.spec`: funding reserves what it records; new shares cost what reaches the
  core.
- `VifiUSDC_LinkedMetaVifi_properties_families_claim_run.spec`: runs the funding, share and vault cash rules at a
  redemption and a withdrawal, from one real start.
- `VifiUSDC_LinkedMetaVifi_properties_families_first_dollar_run.spec`: runs what new shares bring the core, from one
  real start.
- `VifiUSDC_LinkedMetaVifi_properties_families_funding_run.spec`: runs a funding call that records new funding and
  reserves as much, from one real start.
- `VifiUSDC_LinkedMetaVifi_properties_pricing_epoch_one_run.spec`: runs epoch 1's pricing, and its refusal inside a
  running operation, from one real start.
- `VifiUSDC_LinkedMetaVifi_properties_settlement_fees.spec`: when funding, pricing, deposits and mints may add manager
  fees.
- `VifiUSDC_LinkedMetaVifi_properties_settlement_fees_family.spec`: a call adds manager fees only if the settling epoch
  is unpriced or paid in full.
- `VifiUSDC_LinkedMetaVifi_properties_settlement_fees_family_funding_run.spec`: runs a funding call that pays epoch 1 in
  full and then books its fee, from one real start.
- `VifiUSDC_LinkedMetaVifi_properties_settlement_fees_funding_run.spec`: runs a funding call that reserves cash and
  books a waiting fee, from one real start.
- `VifiUSDC_LinkedMetaVifi_properties_settlement_fees_governance.spec`: when a fee reset may add or credit manager fees.
- `VifiUSDC_LinkedMetaVifi_properties_settlement_fees_mint_run.spec`: runs a deposit and a mint that each pay epoch 1 in
  full and book a waiting fee, from one real start.
- `VifiUSDC_LinkedMetaVifi_properties_settlement_fees_pricing_run.spec`: runs epoch 1's pricing, which books its exit
  fee for the manager, from one real start.
- `VifiUSDC_LinkedMetaVifi_properties_settlement_fees_reach.spec`: pricing, a deposit, a mint or a funding call can
  credit the manager with a queued fee.
- `VifiUSDC_LinkedMetaVifi_properties_settlement_fees_reset_run.spec`: runs a fee reset, which books a day's management
  fee for the manager, from one real start.
