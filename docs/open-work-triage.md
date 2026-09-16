# Open-work triage, 2026-09-16

A triage of the open work against `main` at `194d881`, the merge of #168: 43 issues and 4 pull
requests at the time of writing. Two of those PRs are now closed (#146 by this triage, #147 by its
author the same day) and issue #51 is rewritten to the target named below. Use it to decide what
still describes work worth doing.

Method: for each item, the artifacts it names were probed across `src/`, `script/`, `test/`,
`tooling/`, `buildspecs/` and `docs/`, and cross-checked against the merged history and the
branch's mergeability. A "0 hits" note means the symbol does not exist on `main` at all. Where an
item's file names have moved (the core is `MetaVifi`, not `ViFiCore`; the scripts are `00` to `03`
plus `DeployVifi`, not `DeployViFiCore`), the substance was judged, not the name.

Verdict legend:

- **done**: implemented; close with the pointer in the row.
- **superseded**: the rented-infra / POC design moved past it; close.
- **partial**: some tasks landed; re-scope the remainder.
- **keep**: still relevant.
- **deferred**: postponed by a recorded decision.

Net: 14 items closeable (7 issues done, 5 issues superseded, 2 PR branches superseded), 9 issues
to re-scope, 21 issues to keep, 1 deferred, and one PR in a live review (#172). Four issues need
the original author's word before closing, listed at the end.

Note on the word superseded, because it means two different things below. A **branch** is
superseded when the files it edits no longer exist and a rebase is not mechanical; the **feature**
it carries can still be owed. #146 is the case in point: its branch is dead, its feature is
missing.

## Pull requests

| PR | What it is | Verdict | Why |
|---|---|---|---|
| [#142](https://github.com/ViFiLabs/protocol/pull/142) | build: chain core, router, and lens deploy targets | superseded, close | Its targets name `DeployViFiSystem`, `DeployViFiCore` and `DeployViFiLens`, none of which exist on `main`; it conflicts against the whole chain-aware deploy surface, which landed through #168 and the network-config refactor; the `--sender` fix it carries landed as `VIFI_SENDER`; and the Lens it deploys has no contract on `main`. One piece is unique and still wanted, see below |
| [#146](https://github.com/ViFiLabs/protocol/pull/146) | feat(ayc): reallocate batch over the airlock passages (Resolves #51) | branch superseded, closed 2026-09-16; feature still owed | **The branch is dead**: all 37 files live in the pre-rewrite tree (`src/ViFiCore.sol`, `src/libraries/Airlock.sol`, `src/libraries/CoreSlots.sol`, `test/utils/LockHarness.sol`, `test/ViFiCoreReallocate.t.sol`, 16 stale snapshot files), none exist on `main`, and the PR was `CONFLICTING`, so no rebase is mechanical. **The feature is not superseded**: `reallocate` has 0 hits on `main`, and the passages the PR composes landed renamed (`markYield`, `pushToHub`, `pullFromHub`, `deployHubToHeadroom`, `convertExcessHeadroom`, `addDepth`/`removeDepth`). The missing slice is the internal `_reallocate(passage, ccy, amount)` edge over them plus the Allocator-gated external batch, which is what issue #51 now asks for |
| [#147](https://github.com/ViFiLabs/protocol/pull/147) | feat(core): registerCurrency genesis (Resolves #36) | superseded, and already closed by its author on 2026-09-16 | The intent landed in the rewrite: `MetaVifi.registerCurrency` with `GenesisMath` and `ViFiFactory.createCurrency`, exercised by `test/Genesis.t.sol` and live on Base Sepolia. Recorded here so nobody reopens it: issue #36 is done |

**Salvage from #142**: the frontend ABI and address manifest. `tooling/` holds only
`check_event_surface.py`, and there is no `deployments/<chain>.json` and no
`tooling/export_deployment_manifest.py` on `main`, while `output/` is gitignored and the
`broadcast/` records are not a frontend-shaped artifact. That is a real gap, worth its own small
issue plus a fresh PR.

**Out of scope here**: #172 (`feat(governance)!`, opened today) is the fresh governance PR, so it
is not triaged. Two notes for whoever reviews it: it conflicts with `main` after #168 touched the
same scripts and `config.toml`, so it needs a rebase first; and it carries `test/Pause.t.sol`,
`test/GovernanceDelay.t.sol` and `test/GovernanceGates.t.sol`, which overlap issues #39, #46 and
#120, so those three can be absorbed once it merges.

## Issues

### Done, close with a pointer

| # | Issue | Evidence on `main` |
|---|---|---|
| [#32](https://github.com/ViFiLabs/protocol/issues/32) | putFloat and drawFloat float pair | `src/MetaVifi.sol:802`, `:829`, both `onlyFloatStrategy`, bound once by `setFloatStrategy`. The vault is `MetaVifiFloatStrategy`, the rented-Yearn variant of the spec's Vault |
| [#36](https://github.com/ViFiLabs/protocol/issues/36) | registerCurrency genesis | `src/MetaVifi.sol:1194` plus `GenesisMath.construct`: opens at `P_R == O_R` or reverts. Staging staleness is vacuous here, params pass directly with no staging window |
| [#50](https://github.com/ViFiLabs/protocol/issues/50) | ssAMM genesis seeding, Issuer first Guarantor | `src/ViFiFactory.sol:318` `seedCurrencyStableLeg`; verified live on Base Sepolia (G-book `2.7786e25` shares, Issuer holds all but the 1,000 locked minimum) |
| [#57](https://github.com/ViFiLabs/protocol/issues/57) | numbered-bootstrap script taxonomy | `script/00` to `03`, `DeployVifi.s.sol`, `script/helpers/Deploy.sol`, `script/README.md` are exactly that shape |
| [#83](https://github.com/ViFiLabs/protocol/issues/83) | divestExactIn and the isSynchronous class | `src/BaseAYCAdapter.sol:76` `withdrawExact` is the exact-in exit, `:106` `isSynchronous()` is the admission class |
| [#118](https://github.com/ViFiLabs/protocol/issues/118) | second event declaration site | `tooling/check_event_surface.py:9-15` already admits `IVifiUSDC.sol` and `IMetaVifi.sol` |
| [#119](https://github.com/ViFiLabs/protocol/issues/119) | bind the non-rotatable Vault address | `setFloatStrategy` is one-shot, and `Deploy.bindFloatStrategy` runs it inside the genesis broadcast |

### Superseded by the current design, close

| # | Issue | Why |
|---|---|---|
| [#53](https://github.com/ViFiLabs/protocol/issues/53) | per-currency ERC20Proxy over the 6909 table | The POC ships real ERC-20 legs (`src/FT.sol`, `src/RT.sol`, `src/base/SplitLeg.sol`) with core-only mint and burn. No 6909 proxy exists |
| [#75](https://github.com/ViFiLabs/protocol/issues/75) | type the delta key as a UDVT | `_accountDelta` and a first-party `CurrencyDelta` type are gone. The only delta read is v4's own `poolManager.currencyDelta` (`src/ViFiRouter.sol:339`) |
| [#98](https://github.com/ViFiLabs/protocol/issues/98) | consolidate the core test drivers behind one fixture | `test/utils/LockHarness.sol` and `RouterFixtures.sol` no longer exist. The suite is per-domain files plus `test/ForkFixture.sol` and `test/MetaVifiHarness.sol` |
| [#145](https://github.com/ViFiLabs/protocol/issues/145) | pre-broadcast chain guard for the lens deploy script | No lens script exists anywhere in the tracked tree, so the premise is stale. The guard belongs to whatever lens deploy lands later |
| [#11](https://github.com/ViFiLabs/protocol/issues/11) | cut over from GitHub Actions to CodeBuild | `.github/workflows/` holds only `checks.yml`, the deliberate PR-title exception, and all three gates are `buildspecs/*.yml` with the AGENTS CI section written. Only the branch-protection settings remain, and those are repository configuration rather than code |

### Partial, re-scope the remainder

| # | Issue | Landed | Owed |
|---|---|---|---|
| [#54](https://github.com/ViFiLabs/protocol/issues/54) | termination doors and the rate lock | `MetaVifi.terminate` and `src/lib/TerminationLib.sol` | `foreclose`, the collateral door, the tolled grace window (`foreclose`: 0 hits) |
| [#55](https://github.com/ViFiLabs/protocol/issues/55) | shortfall waterfall, spec first | `src/lib/WaterfallLib.sol` implements the impairment path | the sibling spec the issue asks to write first |
| [#101](https://github.com/ViFiLabs/protocol/issues/101) | audit the core-router protection boundary | `src/ViFiRouter.sol` exists with the boundary reasoning in its docblock | the guards it names (`VARQ__ZeroOutput`, `SSAMM__ZeroOutput`: 0 hits) are gone and there is no audit artifact. Likely resolved by the rewrite; confirm with the author |
| [#48](https://github.com/ViFiLabs/protocol/issues/48) | compiled guardrails | Factory ranges (`MAX_SSAMM_A`, `MAX_GAMMA`, `MAX_ALPHA_BPS`) and the `GenesisMath` refusals | validation on every Curator and Allocator setter, which do not exist yet |
| [#37](https://github.com/ViFiLabs/protocol/issues/37) | rule how `nav()` is kept as the registry grows | `navL()` documents the unbounded enumeration as out of scope for the POC (`src/MetaVifi.sol:2410-2419`) | the ruling itself, for the spec |
| [#115](https://github.com/ViFiLabs/protocol/issues/115) | mis-reporting and silent-adapter defence | `maxGainBps` is the reporting ceiling on the adapter | the ownership question: a wrong or silent adapter valuation against the ledger |
| [#143](https://github.com/ViFiLabs/protocol/issues/143) | computed getters to the lens and extsload pattern | nothing; `extsload` appears once, in a test comment | the lens pattern, re-scoped against MetaVifi's own headroom (+4,806 bytes at deploy) rather than the 6 KB story the issue cites |
| [#84](https://github.com/ViFiLabs/protocol/issues/84) | recognition-preserving divest accounting | it covers a feature that does not exist yet | tie it to #86 before anyone works it |
| [#81](https://github.com/ViFiLabs/protocol/issues/81) | the remaining invariant assertions, I6 through I10 | the P-step rails exist: `_assertRLocation` (`src/MetaVifi.sol:1875`), called from `expansion`, `contraction` and `addDepth` (`:662`, `:798`, `:986`) and inside `AirlockLib.removeDepth`, with canon's I1 and I2 handled in the maths (`:2270`, `:1838`) | the ticket's I6 to I10 belong to the pre-rename `CoreStorage` architecture, so the remainder needs re-mapping before it can be worked |

### Keep, still relevant

| # | Issue | Probe |
|---|---|---|
| [#40](https://github.com/ViFiLabs/protocol/issues/40) | OracleGate validity guard per currency | `OracleGate`: 0 hits. `ChainlinkRateSource` is the permissive stub it replaces |
| [#44](https://github.com/ViFiLabs/protocol/issues/44) | Guarantor cooldown and release | `initiateCooldown`: 0 hits |
| [#46](https://github.com/ViFiLabs/protocol/issues/46) | timelock modifier classes | no timelock machinery exists; #172 carries governance delay tests |
| [#47](https://github.com/ViFiLabs/protocol/issues/47) | the rent stream | `collect(`: 0 hits. The `qU` and `bU` alpha and beta split exists, the Guarantor rent does not |
| [#51](https://github.com/ViFiLabs/protocol/issues/51) | reallocate batch over the airlock passages | `reallocate`: 0 hits. The passages exist individually: `pushToHub`, `pullFromHub`, `deployHubToHeadroom`, `addDepth`, `removeDepth`, `convertExcessHeadroom`. #146 was the attempt, and it is superseded |
| [#52](https://github.com/ViFiLabs/protocol/issues/52) | ViFiKeeper periphery | no keeper contract exists |
| [#56](https://github.com/ViFiLabs/protocol/issues/56) | pre-audit security hardening pass | no `nonReentrant` in the core, which AGENTS section 6 asks for as defense-in-depth |
| [#82](https://github.com/ViFiLabs/protocol/issues/82) | wire fundingN into the funding rule | `fundingN`: 0 hits. `lambda` exists, `n` does not |
| [#86](https://github.com/ViFiLabs/protocol/issues/86) | settlement divest on the USDC take leg | `divest`: 0 hits |
| [#85](https://github.com/ViFiLabs/protocol/issues/85) | event-surface append for the settlement divest | no `Divest` event on the surface (`src/interfaces/IMetaVifi.sol`); it lands with #86 |
| [#108](https://github.com/ViFiLabs/protocol/issues/108) | developer-workflow guardrails for snapshots, line endings, CI discoverability | no `.gitattributes` exists, so the line-ending half is still open, and AGENTS does not state that `snapshots/*.json` is recorded only by `make snapshot` |
| [#87](https://github.com/ViFiLabs/protocol/issues/87) | quoter reads synchronous divest depth | no quoter contract exists at all |
| [#113](https://github.com/ViFiLabs/protocol/issues/113) | stepAdapterCap and the exposure-cap ramp | `stepAdapterCap`, `AdapterCapStepped`: 0 hits |
| [#120](https://github.com/ViFiLabs/protocol/issues/120) | Guardian pause state and the isPaused view | `isPaused`, `pausedUntil`: 0 hits; #172 carries a pause test |
| [#144](https://github.com/ViFiLabs/protocol/issues/144) | fork-suite apparatus for both sUSDS adapters | `FORK_BLOCK_MAINNET`: 0 hits. The buildspecs set only `RPC_BASE` and `RPC_BASE_SEPOLIA` |
| [#169](https://github.com/ViFiLabs/protocol/issues/169) | SusdsAdapter pins its addresses through src/Addresses.sol | filed against current main; the fix direction is constructor injection |
| [#170](https://github.com/ViFiLabs/protocol/issues/170) | spike the ssAMM on StablePairHook instead of SSAMMHook | `SSAMMHook` still extends `BaseCustomCurve` |
| [#171](https://github.com/ViFiLabs/protocol/issues/171) | coverage cannot run, AirlockLib stack-too-deep | `src/lib/AirlockLib.sol` is still in the tree and `buildspecs/coverage.yml` still runs unoptimized `forge coverage` |
| [#17](https://github.com/ViFiLabs/protocol/issues/17) | classify time parameters and compiled floors (OQ-4) | documentation task, not landed |
| [#39](https://github.com/ViFiLabs/protocol/issues/39) | role wiring across the permission matrix | `setRole`: 0 hits. Deliberately P1 per the spec, and #172 is the implementation |
| [#63](https://github.com/ViFiLabs/protocol/issues/63) | research versioned logic contracts | `docs/extraction-spike.md` covers the EIP-170 half, not the upgradeability question |

### Deferred by a recorded decision

| # | Issue | Decision |
|---|---|---|
| [#10](https://github.com/ViFiLabs/protocol/issues/10) | run release-please from CodeBuild | The AGENTS CI section states releases stay manual "pending GitHub write-back (protocol#5 decision)", naming protocol#10 explicitly |

### Confirm with the author before closing

- [#101](https://github.com/ViFiLabs/protocol/issues/101), the router boundary audit: the guards it names are gone, which reads as resolved by the rewrite, but no artifact records the audit.
- [#84](https://github.com/ViFiLabs/protocol/issues/84), recognition-preserving divest accounting: it only makes sense once #86 lands.
- [#55](https://github.com/ViFiLabs/protocol/issues/55), the waterfall: the code landed in `WaterfallLib` without the spec the issue asks to write first.
- [#81](https://github.com/ViFiLabs/protocol/issues/81), the invariant suite: its I6 to I10 are named against the pre-rename architecture, so the surviving list needs re-deriving.

### Cleanup worth one pass

Several surviving issues still name artifacts that no longer exist: `ViFiCore`, `ViFiKeeper`,
`DeployViFiCore.s.sol`, the 6909 table, and the ERC20Proxy. Relabel or edit those to the MetaVifi
names before anyone picks them up, so a new contributor does not hunt for paths that moved.
