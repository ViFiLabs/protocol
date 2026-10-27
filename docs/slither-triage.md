# Slither triage

**Run**: Slither 0.11.5 on 2026-10-27 over `src/` without `src/mocks/`, at the audit commit `ba7913f` (issue #305). The first run, at `5707ca6` on 2026-10-19, also gave 121 results. Issue #312 asks for this triage.

```bash
forge build --build-info --skip 'test/**' --skip 'script/**'
slither . --foundry-ignore-compile --filter-paths "lib/|test/|script/|src/mocks/"
```

Slither analysed 160 contracts with 101 detectors and gave 121 results. Each result has one of three dispositions:

- **Accepted**: reviewed, the code stays, and the reason is given.
- **Tracked**: an open issue or PR owns it.
- **Follow-up**: only a change to `src/` removes it. Issue #322 holds these.

| Impact | Results | Accepted | Tracked | Follow-up |
|--------|---------|----------|---------|-----------|
| High | 1 | 0 | 1 | 0 |
| Medium | 58 | 56 | 1 | 1 |
| Low | 42 | 25 | 3 | 14 |
| Informational | 19 | 17 | 1 | 1 |
| Optimization | 1 | 1 | 0 | 0 |
| **Total** | **121** | **99** | **6** | **16** |

## High

| Detector | Site | Disposition |
|----------|------|-------------|
| `reentrancy-balance` | `VifiKeeper._pullIssuer` reads the core's USDC balance, runs the Permit2 batch that also pulls the untrusted rwaFiat, then checks `received < stake` | Tracked: issue #56 (hostile rwaFiat). A reentrant USDC inflow during the rwaFiat transfer can only raise `received`, so it could only hide a short USDC pull. USDC pays the exact amount or reverts, and `createCurrency` is a Curator door. The `arbitrary-send-erc20` result of the first run is gone: issue #235 moved the Issuer's consent to Permit2 |

## Medium

| Detector | Results | Disposition |
|----------|---------|-------------|
| `reentrancy-no-eth` | 9 in `VifiUSDC`: `withdraw`, `redeem`, `fulfillEpoch` (2), `clearDust`, `fund`, `_settleDeposit` (2), `_headEpoch` | Accepted: every public entry that reaches them is `nonReentrant` (`ReentrancyGuardTransient`): `deposit`, `mint`, `redeem`, `withdraw`, `fulfillEpoch`, `fund`, `clearDust` and `setFees` |
| `reentrancy-no-eth` | 1 in `MetaVifi.registerCurrency` | Tracked: it is `onlyFactory` and has no `nonReentrant`. The review of the direct doors decides (issue #56) |
| `incorrect-equality` | 3: `BaseAYCAdapter.valuationInUSDC` (`gross == 0`, `principal == 0`), `SusdsAdapter._grossValueUSD` (`bal == 0`), `ERC4626Adapter._grossValueUSD` (`shares == 0`) | Accepted: each tests for "nothing here" with zero. None depends on an exact balance that a donation could hit |
| `incorrect-equality` | 1: `BaseAYCAdapter.withdrawExact` (`received == usdcOut`) | Accepted: the check fails closed. A mismatch either way reverts this venue's pull, and the core moves on to its next venue. The call is `onlyMetaVifi` and `nonReentrant` |
| `uninitialized-local` | 5: `ssAMMHook.claimBook` (`params`), `ViFiFactory.createCurrency` (`c`), `ssAMMHook._moveLegs` (`d0`, `d1`), `VifiUSDC._accrueTimeFees` (`mgmtOwed`) | Accepted: Solidity starts a local at zero, and the code relies on that. The structs are filled field by field, and `d0`, `d1` and `mgmtOwed` stay zero when nothing moves |
| `divide-before-multiply` | 1: `ssAMMHook.settleRent` | Accepted: the payout floors to 6 decimals and the remainder stays with the holder, as the code comment says |
| `unused-return` | 15 tuple reads that drop components: `canCall` (4), `vaultLiquidity` (3), `aycStatus` (3, in `VifiUSDC`), `getSlot0` (2), `proofRequests`, `Math.mul512`, the `removeDepth` read in `MetaVifi._raise` | Accepted: each reads only the components it needs |
| `unused-return` | 5 `poolManager.initialize` calls in `ViFiFactory` | Accepted: the call returns the tick, which nothing uses |
| `unused-return` | 3 `approve` calls in the `SusdsAdapter` and `ERC4626Adapter` constructors | Accepted: USDC and sUSDS are fixed tokens that return true on success |
| `unused-return` | 6 `return Lib.fn(...)` forwards in `MetaVifi`: `GuarantorLib.claimBook`, `VARQLib.forward`, `AirlockLib.removeDepth`, `CoreLib.splitFee`, `AycLib.status`, `WaterfallLib.impairmentResidual` | Accepted: the wrapper returns the library result to its caller |
| `unused-return` | 8 calls made for their effect: `VifiKeeper._createCurrency` (`addLiquidity` shares go to the Issuer), `OracleZk` (`poke`, the gate records its own verdict), `VARQHook` (`settle`), `VifiUSDC._markBeforePricing` (`markYield` books the gain), `ERC4626Adapter` (`deposit`, `withdraw`), `SusdsAdapter` (`swapExactIn`, `swapExactOut`, bounded by `minOut` and `maxIn`) | Accepted: the caller needs the effect and not the number |
| `unused-return` | 1: `WaterfallLib.absorbStage` in `MetaVifi._raise` | Follow-up (issue #322): the function returns `need - remaining`, which is smaller than `need` when a stage lacks funds. Nothing checks that `taken` equals `realized` |

## Low

| Detector | Results | Disposition |
|----------|---------|-------------|
| `timestamp` | 17: pause and epoch checks in `MetaVifi`, `ViFiLens`, `VifiUSDC` and `ssAMMHook`; staleness and rate-window checks in `OracleGate` and `OracleZk` | Accepted: the protocol is time based (epochs, pause deadlines, oracle staleness, the `tau` lock). A validator can skew a timestamp by seconds only |
| `events-maths` | 7: `putFloat`, `drawFloat`, `reserveFloat`, `releaseFloat`, `accrueManagerFee`, `registerCurrency`, `requestRemoveLiquidity` | Follow-up (issue #322): add an event or accept the gap in writing |
| `reentrancy-events` | 3 in `VifiUSDC`: `_settleDeposit`, `_deliver`, `_fund` | Accepted: reached only through `nonReentrant` entries |
| `reentrancy-events` | 2: `VARQHook._beforeSwap`, `ssAMMHook._moveLegs` | Tracked: issue #56 |
| `reentrancy-benign` | 2 in `VifiUSDC`: `_fund`, `_prepareDeposit` | Accepted: reached only through `nonReentrant` entries |
| `shadowing-local` | 1: `y` in `ssAMMMath.d` shadows the function `y` | Tracked: issue #309 (the compiler warning at `ssAMMMath.sol:25`) |
| `shadowing-local` | 3: `oR`, `eU`, `cU` in `IViFiLens` | Follow-up (issue #322): rename the return names |
| `missing-zero-check` | 4: `ssAMMHook.bindCurrency` (`core_`), `VifiKeeper` constructor (`_governance`), `ViFiFactory` (`vpammHook_`), `vpAMMHook` constructor (`_metaVifi`) | Follow-up (issue #322): add the check or accept the gap in writing |
| `calls-loop` | 3: `VifiUSDC._dischargeDust` calls `releaseFloat` on the core inside a loop, reached from `redeem`, `withdraw` and `clearDust` | Accepted: `clearDust` stops at `MAX_DUST_CLEAR` (32). The other loop walks the controller's own epoch list. The call goes to the core |

## Informational and Optimization

| Detector | Results | Disposition |
|----------|---------|-------------|
| `naming-convention` | 10: the leading-underscore arguments of `VifiUSDC.setFees` and `setEpochTiming`, the contracts `vpAMMHook`, `ssAMMHook` and `ssAMMMath`, and the event `ssAMMSwept` | Accepted: `AGENTS.md` sets the naming rules, and the `ssAMM` and `vpAMM` names are the protocol's own words |
| `missing-inheritance` | 1: `VifiKeeper` does not inherit `IVifiKeeperMark`, the one-function interface `VifiUSDC` declares inline | Tracked: issue #221 adds the keeper and factory interfaces |
| `costly-loop` | 2: `VifiUSDC._closeEpoch` writes `settlementEpoch` | Accepted: the callers are bounded as in `calls-loop`, and the write happens once per closed epoch |
| `assembly` | 1: `OracleZk._verify` | Accepted: one memory-safe block that passes on the verifier's revert data |
| `low-level-calls` | 1: `OracleZk._verify` | Accepted: a plain CALL to the Reclaim verifier, which is not `view`. The code comment gives the reason, and the print is stored before the call |
| `unused-state` | 1: `Q96` in `MetaVifi` | Follow-up (issue #322): remove the constant |
| `unused-state` | 3: `retiredThetaBreachedAtOf`, `pausedForOf`, `pauseStartedAtOf` in `MetaVifi` | Accepted: retired mappings kept on purpose so the slots after them keep their positions. The code comment says so |
| `constable-states` (Optimization) | 1: `MetaVifi.adapter` | Accepted: the slot is deprecated and reserved on purpose, so the storage layout stays. The NatSpec says so |
