The setup of the vault's scene: its base and storage, and the helpers of each topic.

Folders:
- `core/`: the vault's storage, its neighbours' models, and the helpers of its state, access and revert rules.
- `high_level/`: the starting points and helpers of the rules that follow one vault call end to end.
- `pricing/`: the fee and price formulas the vault's fee and pricing rules compare against.

Files:
- `VifiUSDC_base.spec`: the vault's base: its contract alias, constants and bounds, its own share code always running.
- `VifiUSDC_definitions.spec`: the VifiUSDC valid state spec's helpers.
