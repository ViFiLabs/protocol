# Slither triage

**Run**: Slither 0.11.6 on 2027-01-02 over `src/` without `src/mocks/`, at `main` commit `14338399`, which has the fixes that this triage led to. It analysed 186 contracts with 102 detectors and gave 298 results. Line numbers are those of `14338399`.

The triage was done on a run of 2027-01-01 at `0a42531a`, before the fixes, which gave 295 results. That run could not read 11 first-party functions. With the first workaround below, Slither reads 8 of them and gives 3 more results, all `timestamp` in `OtcLib`. The same tool gives the same 298 results on the code before the fixes, so the fixes add no result.

This file replaces the triage of 2026-10-19 (121 results at `5707ca6`). That run used the path filter `lib/`, which also matches `src/lib/`, so it left out every library of the core. The filter below leaves out only the dependencies. 112 of the 298 results are in `src/lib/`.

```bash
forge build --build-info --skip 'test/**' --skip 'script/**'
slither . --foundry-ignore-compile --filter-paths "(?<!src/)lib/|test/|script/|src/mocks/"
```

The command alone does not give these results. Slither 0.11.6 needs two workarounds, which a small Python wrapper applied. Neither one changes a detector.

1. **Library names.** Two libraries are called `Errors`: `src/utils/Errors.sol` and the one of OpenZeppelin. Slither finds a library by its name alone, and can take the wrong one. It then skips functions that use an error of ours: 151 functions were skipped at `14338399`, with no stop and a result count that looks normal. Before the analysis, the wrapper points each name in a file to the contract that the compiler lists for that file (`exportedSymbols` in the build info).
2. **One call.** Slither stops on the call to `_residualAgainst` at `WaterfallLib.sol:469`, which it reads with one argument too many. The wrapper skips Slither's constant-type step for that one call.

After a run, count the `Impossible to generate IR` lines in the output. A correct run at `14338399` has 6: the 3 functions listed below and 3 in the `EIP712` contract of OpenZeppelin.

Each result has one of two dispositions:

- **Accepted**: reviewed, the code stays, and the reason is given.
- **Fixed**: `src/` changed because of the result.

| Impact | Results | Accepted | Fixed |
|--------|---------|----------|-------|
| High | 2 | 1 | 1 |
| Medium | 114 | 114 | 0 |
| Low | 138 | 138 | 0 |
| Informational | 43 | 43 | 0 |
| Optimization | 1 | 1 | 0 |
| **Total** | **298** | **297** | **1** |

Two readers went through the first 295 results. The second one got each suspicion without the first one's reason or verdict. One reader checked the 3 later ones.

## High

| Detector | Site | Disposition |
|----------|------|-------------|
| `reentrancy-balance` | `VARQLib._collect` takes a direct caller's payment as the rise of the core's balance around `varqCallback` | Fixed: the pattern is the design, and it is safe only while nothing else can raise the core's USDC inside the callback. `MetaVifi.delistAdapter` broke that rule: it sweeps a venue's USDC to the core and had no guard. It now carries `nonReentrant` ([PR #602](https://github.com/ViFiLabs/protocol/pull/602), `test/DelistInCallback.t.sol`). Slither still reports the pattern, which stays |
| `reentrancy-balance` | `VifiKeeper._pullIssuer` checks the USDC stake by a balance difference | Accepted: the stake moves first, through Permit2, and it is exact. The rwaFiat transfer that follows can only lower the core's USDC, which makes the check revert |

## Medium

| Detector | Results | Disposition |
|----------|---------|-------------|
| `reentrancy-no-eth` | 8 in `VifiUSDC`: `withdraw`, `redeem`, `fulfillEpoch`, `clearDust`, `fund`, `_settleDeposit` (2), `_headEpoch` | Accepted: every entry that reaches them is `nonReentrant`, and the vault's price reads revert while the core's guard is held |
| `reentrancy-no-eth` | 2 in `MetaVifi`: `claimFiat`, `claimRent` | Accepted: both are `nonReentrant`, the ledgers move before the payout, and the friction is booked against a fresh read of the float |
| `incorrect-equality` | 1: `BaseAYCAdapter.withdrawExact` requires the amount received to equal the amount asked | Accepted: the balance is read directly around the withdrawal, so a donation cannot break it. A mismatch fails safe |
| `incorrect-equality` | 25 other sites in `AycLib` (6), `WaterfallLib` (4), `TerminationLib` (4), `MetaVifi` (4), `ERC4626Adapter` (2), `SusdsAdapter` (2), `ViFiLens` (2) and `BaseAYCAdapter` (1) | Accepted: each tests for zero, an enum value or a sentinel. None needs an exact balance |
| `uninitialized-local` | 27: 5 in `ReclaimProofUtils`, 6 in `AycLib`, 4 in `OtcLib`, 3 in `ssAMMHook`, 2 each in `VifiUSDC` and `WaterfallLib`, 1 each in `AirlockLib`, `TerminationLib`, `VARQLib`, `ViFiFactory` and `ViFiLens` | Accepted: Solidity starts a local at zero, and zero is the right start value at each site. Structs are filled field by field before they are read |
| `divide-before-multiply` | 3: `VARQLib.exercisable`, `VARQLib._vpammExit`, `ssAMMHook.settleRent` | Accepted: each floors to whole USDC units on purpose. The remainder stays with the protocol or with the holder's pending rent |
| `unused-return` | 4 `canCall` reads in `_onlyGovernance` | Accepted: the delay does not matter, since a delayed caller is refused |
| `unused-return` | 17 tuple reads that drop components | Accepted: each reads only the components it needs |
| `unused-return` | 5 `poolManager.initialize` calls in `ViFiFactory` | Accepted: the call returns the tick, which nothing uses |
| `unused-return` | 9 venue calls: `ERC4626Adapter` (3), `SusdsAdapter` (3), `AycLib.redeemRetired` (2), `AycLib.delistAdapter` (1) | Accepted: the core measures the result by its own balance or by the venue's valuation, and the PSM calls are bounded by `minOut` or `maxIn` |
| `unused-return` | 3 `settle` calls: `AirlockLib._pay`, `VARQLib._pay`, `VARQHook._beforeSwap` | Accepted: a wrong amount leaves a delta, and the PoolManager's lock then reverts |
| `unused-return` | 3 `addLiquidity` calls: `GuarantorLib.addLiquidity` (2), `VifiKeeper._createCurrency` | Accepted: the library measures the shares from the hook and checks the minimum. At genesis the shares go to the Issuer |
| `unused-return` | 3 range checks: `toInt128` (2) in `ssAMMHook._payOut`, `ssAMMMath.d` in `_getUnspecifiedAmount` | Accepted: the call is there to revert on a value out of range |
| `unused-return` | 1 existence check: `CoreLib.currency` in `TerminationLib.pause` | Accepted: it reverts for an unknown currency |
| `unused-return` | 2 calls made for their effect: `OracleZk.publishRate` (`poke`), `VifiUSDC._markBeforePricing` (`markYield`) | Accepted: the callee records its own result |
| `unused-return` | 1: `WaterfallLib.absorbStage` in `TerminationLib.raise` | Accepted: the stage is asked for exactly the dollars that the pulls just put into the live hubs, so it always takes them all. `test_record_theRaiseWritesTheHubDownByExactlyWhatItRaised` and its fuzz test show that the hub ends where it started |

## Low

| Detector | Results | Disposition |
|----------|---------|-------------|
| `timestamp` | 65 in the oracle, pause, epoch, venue, desk and termination code | Accepted: the protocol is time based. Each window is an hour or longer (the mark of the desk decays over seven days), so a small sequencer drift does not decide an outcome. This assumes that the chain limits the drift |
| `calls-loop` | 36 | Accepted: at most 4 venues (`AYC_MAX_VENUES`) and 8 live currencies (`MAX_LIVE_CURRENCIES`), and `clearDust` stops at 32 entries. Two lists have no hard limit and grow slowly: the registry keeps terminated currencies, which only the Curator can add, and a controller's redemption list gains about one entry per epoch at most |
| `reentrancy-events` | 23 | Accepted: an event after a call can only appear out of order. The state is written under a guard or inside a v4 lock |
| `reentrancy-benign` | 4: `MetaVifi.contraction`, `VifiUSDC.setFees`, `_fund`, `_prepareDeposit` | Accepted: reached only through `nonReentrant` entries |
| `missing-zero-check` | 5: `HookBeacon` constructor and `upgradeTo`, `OracleGate.initialize`, `ViFiFactory` constructor (2) | Accepted: each address is called or checked for code in the same function, so zero reverts |
| `events-maths` | 5: `drawFloat`, `putFloat`, `reserveFloat`, `registerCurrency`, `writeDown` | Accepted: a library event (`FloatDrawn`, `CurrencyRegistered`, `AdapterWrittenDown`) or the vault's own event in the same transaction gives the change |

## Informational and Optimization

| Detector | Results | Disposition |
|----------|---------|-------------|
| `naming-convention` | 20 | Accepted: `AGENTS.md` sets the naming rules, and the `ssAMM` and `vpAMM` names are the protocol's own words |
| `assembly` | 8 | Accepted: memory-safe blocks for storage slots, raw reads, gas-capped calls and the verifier's revert data. `test/OtcNavCap.t.sol` pins the two fixed core slots to the compiled layout |
| `dead-code` | 6 in `MetaVifi` and `ssAMMHook` | Accepted: false positives. They are overrides that the UUPS and custom-accounting base contracts call, and their helpers |
| `unused-state` | 4 in `MetaVifi`: `pausedForOf`, `pauseStartedAtOf`, `retiredThetaBreachedAtOf`, `BPS` | Accepted: the three mappings are retired slots that keep the storage layout. `BPS` is an unused internal constant and adds no bytecode |
| `costly-loop` | 2 in `VifiUSDC._closeEpoch` | Accepted: the write happens once per closed epoch |
| `low-level-calls` | 1 in `OracleZk._verify` | Accepted: a plain call to the Reclaim verifier, which is not `view`. The print is stored before the call |
| `cyclomatic-complexity` | 1: the `MetaVifi` constructor | Accepted: it is a list of input checks |
| `too-many-digits` | 1 in `HookBeacon.deploy` | Accepted: it is the creation code of a contract, not a number |
| `constable-states` (Optimization) | 1: `MetaVifi.adapter` | Accepted: the slot is reserved on purpose, so the storage layout stays |

## What Slither could not analyse

Slither could not read 3 first-party functions, so none of its detectors covers them: `ThetaClockLib.repause`, `ssAMMHook._payOut`, and `_checkUpgrade` in `CoreUpgradeGuard`. The second reader read them by hand and found no bug.

## Found while reading the results

| Item | Severity | State |
|------|----------|-------|
| `delistAdapter` inside a `varqCallback` pays for the caller's expansion | Low. Medium if a venue passes its gain ceiling by a large amount | Fixed in PR #602 |
| USDC that a Safe sends to the core can be submitted inside a caller's `varqCallback`, where it counts as that caller's payment. No guard in the core can stop a plain transfer | Low to Medium | Fixed in the [pending-loss runbook](runbooks/operators/respond-to-a-pending-loss.md): a Safe batches the transfer with `markYield` |
| `drawFloat` and `collectManagerFee` hold the float in memory across a venue call. A hub move during the call loses its side of the float | Low, if no approved venue hands control to a third party during a withdrawal. Not checked for the launch venues | Fixed in [PR #603](https://github.com/ViFiLabs/protocol/pull/603), with `test/FloatReentry.t.sol` |
| The `MetaVifi` upgrade path does not compare the new logic's USDC, PoolManager or governance address with the live one on-chain | Info | The upgrade runbook and script own this check |
| The unguarded reads of the core (`navL`, `maxDraw`, `deployableFloat`, `aycStatus`, `theta`) answer with a mid-trade value inside a `varqCallback` | Info | Known, `AUDIT_READINESS.md` section 8. Do not price from them on-chain |
| A rwaFiat token with a callback can hide or cause `Keeper__GenesisDilutesVault` at genesis | Info | Accepted: it needs a hostile token that the Curator approved, and the signed parameters alone set the dilution |
