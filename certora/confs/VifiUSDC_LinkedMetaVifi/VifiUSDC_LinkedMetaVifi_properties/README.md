Run settings: funding, pricing, deposits, mints and claims across the vault and the core.

Files:
- `close_share_price_close.conf`: the share price after a close that follows an epoch's pricing, from the state it
  leaves.
- `close_share_price_point_checks.conf`: the core's answers to the vault's checks before a price, at the genesis books.
- `close_share_price_point_light.conf`: an epoch priced and then the currency closed, checks answered.
- `close_share_price_point_loop1.conf`: an epoch priced and then the currency closed, loops run once.
- `close_share_price_pricing.conf`: what pricing an epoch leaves at the genesis books, before a close.
- `properties.conf`: funding and pricing reserve what the vault records paid, fees reach the manager, and claims can
  fall short.
- `properties_capacity_venue_point.conf`: from one start, an announced claim paid out of a venue, loops run once.
- `properties_capacity_views.conf`: whole announced claims, and refused deposits and mints, loops run once.
- `properties_capacity_views_fee_up.conf`: the deposit and mint functions at their limits, the fee rounded up.
- `properties_capacity_views_fee_up_one_venue_answer.conf`: a deposit and a mint under an open limit, the fee rounded
  up, one answer per venue.
- `properties_capacity_views_points.conf`: the deposit and mint functions at the deposit point, loops run once.
- `properties_capacity_views_reach.conf`: each function can complete at its view's amount at one point, loops run once.
- `properties_capacity_views_zero_receiver.conf`: a deposit to the zero address, the stable pools answering from their
  own books.
- `properties_claim_cover.conf`: a claim under an unmarked loss against the other claimants.
- `properties_claim_cover_loop1.conf`: a claim under an unmarked loss, loop bound 1, mulDiv bracketed.
- `properties_claim_paid_short.conf`: a claim paid short by a venue's rounding, from one real start, loops run once.
- `properties_deposit.conf`: what a deposit and a mint through the vault do to the core.
- `properties_deposit_first_dollar.conf`: what a deposit and a mint bring the core, from one real start.
- `properties_deposit_inside_an_operation.conf`: a deposit and a mint refused inside a running operation, from one real
  start.
- `properties_deposit_mint_charge_loop1.conf`: a mint adds exactly what it charges to the core, loops run once.
- `properties_deposit_point.conf`: the deposit's float reach at one declared point, loops run once.
- `properties_families.conf`: the funding, share and vault cash rules at every vault function.
- `properties_families_claim.conf`: the funding, share and vault cash rules at a redemption and a withdrawal, from one
  real start.
- `properties_families_first_dollar.conf`: what new shares bring the core, from one real start.
- `properties_families_funding.conf`: a funding call records new funding and reserves as much, from one real start.
- `properties_pricing_epoch_one.conf`: epoch 1's pricing, and its refusal inside a running operation, from one real
  start.
- `properties_settlement_fees.conf`: the manager fee against the settlement epoch at its four functions.
- `properties_settlement_fees_family.conf`: the manager fee against the settlement epoch over every vault function.
- `properties_settlement_fees_family_funding.conf`: a funding call pays epoch 1 in full and books its fee, from one real
  start.
- `properties_settlement_fees_funding.conf`: a funding call reserves cash and books a waiting fee, from one real start.
- `properties_settlement_fees_governance.conf`: the manager fee against the settlement epoch at the fee reset.
- `properties_settlement_fees_mint.conf`: a deposit or a mint pays epoch 1 in full and books a waiting fee, from one
  real start.
- `properties_settlement_fees_pricing.conf`: epoch 1's pricing books its exit fee for the manager, from one real start.
- `properties_settlement_fees_reach.conf`: the manager fee's four functions reached from the fee rows' start.
- `properties_settlement_fees_reset.conf`: a fee reset books a day's management fee for the manager, from one real
  start.
