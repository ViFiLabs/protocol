The fee and price formulas the vault's fee and pricing rules compare against.

Files:
- `VifiUSDC_depth_fee_floor_answers_definitions.spec`: the core's depth fee floor read on the core's own answer.
- `VifiUSDC_fee_change_marked_definitions.spec`: the vault's book right after a fee change's own mark, which its fees
  bill on.
- `VifiUSDC_fees_rounded_up_definitions.spec`: the code's fee forms, each rounded up to a raw USDC unit.
- `VifiUSDC_fulfilment_rounding_fact_definitions.spec`: the rounding fact of an epoch's fulfilment, stated once.
- `VifiUSDC_high_level_fee_change_mark_definitions.spec`: the keeper's marks a rule has seen, and the vault's fee clock
  when the first of them ran.
- `VifiUSDC_pricing_mint_cost_facts_definitions.spec`: the rounding fact of a mint's net spent on a deposit.
- `VifiUSDC_pricing_parity_accrual_definitions.spec`: the pricing parity rules' accrual parts.
- `VifiUSDC_pricing_parity_funded_share_definitions.spec`: the funded share left of a controller in an epoch.
- `VifiUSDC_pricing_parity_split_definitions.spec`: the pricing parity rules' parts.
- `VifiUSDC_pricing_price_kept_facts_definitions.spec`: the rounding facts of a share price no call lowers.
- `VifiUSDC_pricing_rounding_facts_definitions.spec`: the rounding facts of the vault's price steps, each stated once.
