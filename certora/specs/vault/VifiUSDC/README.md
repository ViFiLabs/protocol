The USDC vault, VifiUSDC: its rules by topic, and the setup they run on.

No rule of this scene covers `initialize` or an upgrade. Read every title as "outside an upgrade".

Bounds:
- Loops run at most 3 times.

Folders:
- `VifiUSDC_access_and_reach/`: who may change the vault's fees and timing, pay a claim or queue shares, and which calls
  can go through.
- `VifiUSDC_erc4626/`: the vault against the ERC-4626 standard: its limits, conversions, payouts and views.
- `VifiUSDC_fees/`: the vault's entry, exit, time and performance fees: when each is charged and at which price.
- `VifiUSDC_high_level/`: what a claim, a redemption, dust clearing or a fee change leaves to every other holder.
- `VifiUSDC_high_level_calls/`: the vault's calls one at a time: what each stores, counts, rounds and pays.
- `VifiUSDC_pricing/`: the price a deposit, a mint or a claim gets, set against the other way to make the same trade.
- `VifiUSDC_reverts/`: when a vault call is refused, and when it must go through.
- `VifiUSDC_state/`: what holds in every reachable state of the vault, what never moves back, and what pricing and
  paying do.
- `setup/`: the setup of the vault's scene: its base and storage, and the helpers of each topic.
