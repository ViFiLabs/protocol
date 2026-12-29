The specifications: one folder per scene, with the models and summaries the scenes share.

Folders:
- `MetaVifi/`: the core, MetaVifi: its rules by topic, and the setup they run on.
- `MetaVifi_LinkedssAMMHook/`: the core run together with the real ssAMM hook, where the Guarantors deposit, exit, claim
  rent and swap.
- `VARQHook_LinkedMetaVifi/`: the VARQ hook run together with the core it calls: swaps by exact input or output, on both
  sides.
- `ViFiFactory/`: the currency factory: the checks on a new currency, the seed it reports and what a creation records.
- `ViFiLens_LinkedMetaVifi/`: the lens over the real core: the share of a raise each currency is shown.
- `VifiGovernance/`: the governance contract: its roles, delays and window, and its one binding of core, keeper and
  vault.
- `VifiKeeper/`: the keeper, the entry point of users and Issuers: what it takes, passes on and refuses.
- `VifiUSDC_LinkedMetaVifi/`: the USDC vault and the core run in one scene: funding, pricing, deposits and claims across
  both.
- `ayc/`: the yield venue adapters: the rules every adapter keeps, and each adapter's own.
- `hooks/`: the three Uniswap v4 hooks: one folder per hook.
- `oracle/`: the rate path: reading a proof, storing its rate and judging it.
- `shared/`: what several scenes share: math summaries, library summaries, contract models and token models.
- `tokens/`: the protocol's token contracts.
- `vault/`: the USDC vault.
