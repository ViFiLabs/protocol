The yield venue adapters: the rules every adapter keeps, and each adapter's own.

Folders:
- `BaseAYCAdapter/`: what every venue adapter keeps, whatever its venue: its cost basis, its valuation and its USDC
  moves.
- `ERC4626Adapter/`: the adapter that puts the protocol's idle USDC into an ERC-4626 vault and takes it back.
- `SusdsAdapter/`: the adapter that puts the protocol's idle USDC into sUSDS through PSM3 and takes it back.
