# The rules every venue adapter keeps

Each AYC venue adapter holds the protocol's USDC in one venue and moves it only on the core's call. These rules state
what every adapter keeps, whatever its venue: how its cost basis moves, that it never values its position above the
basis plus its admitted gain, and that its USDC moves are exact. Each adapter's own file imports them.

- `BaseAYCAdapter_properties.spec`: only a deposit raises the cost basis and only a withdrawal lowers it; the valuation's gain ceiling; exact USDC moves for the core, the venue and the receiver; what the core can deposit and withdraw; the refused payment to the venue's own holder; only the core gets through.
