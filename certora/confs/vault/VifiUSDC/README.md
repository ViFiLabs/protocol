Run settings: the USDC vault, VifiUSDC, one folder per topic of its rules.

Folders:
- `VifiUSDC_access_and_reach/`: run settings: who may change the vault's fees and timing, pay a claim or queue shares,
  and which calls can go through.
- `VifiUSDC_erc4626/`: run settings: the vault against the ERC-4626 standard: its limits, conversions, payouts and
  views.
- `VifiUSDC_fees/`: run settings: the vault's entry, exit, time and performance fees: when each is charged and at which
  price.
- `VifiUSDC_high_level/`: run settings: what a claim, a redemption, dust clearing or a fee change leaves to every other
  holder.
- `VifiUSDC_high_level_calls/`: run settings: the vault's calls one at a time: what each stores, counts, rounds and
  pays.
- `VifiUSDC_pricing/`: run settings: the price a deposit, a mint or a claim gets, set against the other way to make the
  same trade.
- `VifiUSDC_reverts/`: run settings: when a vault call is refused, and when it must go through.
- `VifiUSDC_state/`: run settings: what holds in every reachable state of the vault, what never moves back, and what
  pricing and paying do.
