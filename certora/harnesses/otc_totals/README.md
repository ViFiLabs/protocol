The core's harness with the desk's running totals of a currency, so a start can pin them.

Files:
- `MetaVifiHarness.sol`: the core's harness with the net fiat the desk sold and the net USDC it booked as a view.

Four run files of the core's high level rules use it, each for a desk that has never filled:
`high_level_otc_held_purchase_sale_point.conf`, `high_level_otc_next_block_fill_point.conf`,
`high_level_otc_price_lift_sale_point.conf` and `high_level_otc_same_block_fill_point.conf`.
