# Unit tests: what each vault call does

These rules read the vault's calls one at a time. They state what a setter stores, how conversions, previews and net
views count and round, what a request or a withdrawal records and pays, and the price a deposit mints at or an epoch
strikes.

- `VifiUSDC_unit_tests.spec`: setters store what they are given; fee switch, valuation requests, equity at zero, donations leave prices.
- `VifiUSDC_unit_tests_first_*`, `VifiUSDC_unit_tests_mark_*`, `VifiUSDC_unit_tests_[ms]*price.spec`: the high water mark, the valuation update first, and the price paid.
- `VifiUSDC_unit_tests_fulfilment_price_kept.spec`: pricing an epoch leaves the share price at or above the price it sets, raised only by rounding.
- `VifiUSDC_unit_tests_*_net.spec`, `VifiUSDC_unit_tests_preview_*`, `VifiUSDC_unit_tests_[de][em]*`: how the conversions, net views and previews count and round.
- `VifiUSDC_unit_tests_request_*`, `VifiUSDC_unit_tests_withdraw_*`, `VifiUSDC_unit_tests_pending_*`: what a request and a withdrawal record, show and pay.
- `VifiUSDC_unit_tests_erc7575_interface.spec`: whether the vault claims the ERC-7575 interface id, as ERC-7540 asks of a conforming vault.
