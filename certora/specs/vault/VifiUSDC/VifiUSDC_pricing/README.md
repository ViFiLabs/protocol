# Pricing parity: accrual at a deposit or mint, claims within the funded share

These rules state that a deposit or a mint whose accrual bills both time fees and lowers the NAV can go through, and
that a withdrawal or a redemption claims within the funded share its head epoch has left.

- `VifiUSDC_pricing_mint_price_kept_lemmas.spec`: a mint's gross less its fee keeps the share price, raising it only by rounding.
- `VifiUSDC_pricing_fulfilment_price_kept_lemmas.spec`: a batch paid at the floored strike keeps the share price, raising it only by rounding.
- `VifiUSDC_pricing_parity_accrual_doors.spec` and `VifiUSDC_pricing_parity_funded_share.spec`: how a deposit's or mint's accrual and a claim's funded share price.
