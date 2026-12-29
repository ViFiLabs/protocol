Models of the contracts a scene calls but does not run: venues, PoolManager, factory, keeper, governance.

Folders:
- `setup/`: the storage slots two of the shared models read.

Files:
- `ERC4626VenueAccounting_cvl.spec`: an ERC-4626 vault that keeps its own share accounting.
- `ERC4626Venue_cvl.spec`: the ERC-4626 vault behind ERC4626Adapter: exact cash on the shared ERC20 ledger, every other
  answer free.
- `PSM3Rate_cvl.spec`: spark PSM3 as SusdsAdapter calls it, priced at one conversion rate per block with
  PSM3._getSwapQuote's rounding.
- `PSM3_cvl.spec`: spark PSM3 as SusdsAdapter calls it: two gated swaps on the shared ERC20 ledger and a free preview.
- `Permit2_cvl.spec`: canonical Permit2 as VifiKeeper calls it at genesis: its gates kept, the signature a free verdict
  per owner.
- `PoolManager_cvl.spec`: no scene compiles the v4 PoolManager: its callers meet it through these answers, keyed by the
  PoolManager address. Its one swap is the vpAMM hook's.
- `PoolManager_removal_tie_none.spec`: the removal tie for a scene that compiles no core: no position of the core, so
  nothing to tie.
- `ReclaimVerifier_cvl.spec`: the Reclaim verifiers: a free verdict, and an epoch only a rotation moves.
- `ReentrancyGuardTransient_cvl.spec`: OpenZeppelin ReentrancyGuardTransient: its transient slot as a ghost row per
  contract; the guard's own code runs.
- `VARQCallback_cvl.spec`: the swap payer the core calls back: it may send any amount of the owed token, and other
  tokens besides.
- `ViFiFactory_cvl.spec`: ViFiFactory as the core and VifiKeeper reach it: a recorder returning ghost ids, a ghost
  genesis seed per id.
- `VifiGovernance_cvl.spec`: VifiGovernance's canCall and isCurator as ghost answers keyed by the full question.
- `VifiKeeper_cvl.spec`: VifiKeeper's markYield as the vault calls it before a price: recorded, may refuse, moves
  nothing here.
- `vpAMMHook_cvl.spec`: the vpAMM hook's reserve ledger and stored price as ghosts, with its deposit, withdraw and swap
  pricing restated. The hook's claim balance is not modelled.
