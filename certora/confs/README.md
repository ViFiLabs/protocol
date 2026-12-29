The run settings: one folder per scene, as under `specs/`, and one file per run.

Folders:
- `MetaVifi/`: run settings: the core, MetaVifi, one folder per topic of its rules.
- `MetaVifi_LinkedssAMMHook/`: run settings: the core run together with the real ssAMM hook, where the Guarantors
  deposit, exit, claim rent and swap.
- `VARQHook_LinkedMetaVifi/`: run settings: the VARQ hook run together with the core it calls: swaps by exact input or
  output, on both sides.
- `ViFiFactory/`: run settings: the currency factory: the checks on a new currency, the seed it reports and what a
  creation records.
- `ViFiLens_LinkedMetaVifi/`: run settings: the lens over the real core: the share of a raise each currency is shown.
- `VifiGovernance/`: run settings: the governance contract: its roles, delays and window, and its one binding of core,
  keeper and vault.
- `VifiKeeper/`: run settings: the keeper, the entry point of users and Issuers: what it takes, passes on and refuses.
- `VifiUSDC_LinkedMetaVifi/`: run settings: the USDC vault and the core run in one scene: funding, pricing, deposits and
  claims across both.
- `ayc/`: run settings: the yield venue adapters: the rules every adapter keeps, and each adapter's own.
- `hooks/`: run settings: the three Uniswap v4 hooks: one folder per hook.
- `oracle/`: run settings: the rate path: reading a proof, storing its rate and judging it.
- `tokens/`: run settings: the protocol's token contracts.
- `vault/`: run settings: the USDC vault.

Files:
- `_base.conf`: what every run starts from: compiler, packages, loop bound and prover options.
