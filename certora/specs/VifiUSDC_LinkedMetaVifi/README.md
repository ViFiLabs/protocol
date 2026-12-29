The USDC vault and the core run in one scene: funding, pricing, deposits and claims across both.

Bounds:
- Loops run at most 3 times; some runs set 1 instead.

Folders:
- `VifiUSDC_LinkedMetaVifi_properties/`: funding, pricing, deposits, mints and claims across the vault and the core.
- `VifiUSDC_LinkedMetaVifi_valid_state/`: the vault's invariants in the scene where it calls the real core.
- `setup/`: the setup of the vault run together with the core: its base, its starting points and its helpers.
