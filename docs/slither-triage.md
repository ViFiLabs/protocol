# Slither triage

**Run**: Slither 0.11.5 on 2026-10-19 over `src/` without `src/mocks/`, at `main` commit `5707ca6`. The PR that added this file changed nothing in `src/`, so the result described the code. Issue #312 asked for this triage. Issues #322 and #238 then dealt with the follow-ups: the dispositions below show their state after them. Slither is not installed in the build environment of that change, so the tool was not re-run: the new count of 110 results is the arithmetic of the dispositions, not a measurement, and it counts removals only: a new result, such as `reentrancy-events` on `CurrencyRegistered`, may appear. Re-run it on the audit commit (issue #305).

```bash
forge build --build-info --skip 'test/**' --skip 'script/**'
slither . --foundry-ignore-compile --filter-paths "lib/|test/|script/|src/mocks/"
```

Slither analysed 142 contracts with 101 detectors and gave 121 results. Each result has one of three dispositions:

- **Accepted**: reviewed, the code stays, and the reason is given.
- **Tracked**: an open issue or PR owns it.
- **Fixed**: issue #322 or #238 changed `src/` and the result goes away.

| Impact | Results | Accepted | Tracked | Fixed |
|--------|---------|----------|---------|-------|
| High | 1 | 0 | 1 | 0 |
| Medium | 57 | 56 | 1 | 0 |
| Low | 44 | 31 | 3 | 10 |
| Informational | 18 | 14 | 3 | 1 |
| Optimization | 1 | 1 | 0 | 0 |
| **Total** | **121** | **102** | **8** | **11** |

## High

| Detector | Site | Disposition |
|----------|------|-------------|
| `arbitrary-send-erc20` | `VifiKeeper._createCurrency` pulls the rwaFiat seed from `p.issuer` with `safeTransferFrom` | Tracked: issue #235 makes the Issuer consent directly and not through an allowance |

## Medium

| Detector | Results | Disposition |
|----------|---------|-------------|
| `reentrancy-no-eth` | 9 in `VifiUSDC`: `withdraw`, `redeem`, `fulfillEpoch` (2), `clearDust`, `fund`, `_settleDeposit` (2), `_headEpoch` | Accepted: every public entry that reaches them is `nonReentrant` (`ReentrancyGuardTransient`): `deposit`, `mint`, `redeem`, `withdraw`, `fulfillEpoch`, `fund`, `clearDust` and `setFees` |
| `reentrancy-no-eth` | 1 in `MetaVifi.registerCurrency` | Tracked: it is `onlyFactory` and has no `nonReentrant`. The review of the direct doors decides (issue #56) |
| `incorrect-equality` | 5: `BaseAYCAdapter.withdrawExact` (`usdcOut == 0`), `BaseAYCAdapter.valuationInUSDC` (`gross == 0`, `principal == 0`), `SusdsAdapter._grossValueUSD` (`bal == 0`), `ERC4626Adapter._grossValueUSD` (`shares == 0`), `MetaVifi._settlePause` (`startedAt == 0`) | Accepted: each tests for "nothing here" with zero. None depends on an exact balance that a donation could hit |
| `uninitialized-local` | 5: `ssAMMHook.claimBook` (`params`), `ViFiFactory.createCurrency` (`c`), `ssAMMHook._pullLegs` (`d0`, `d1`), `VifiUSDC._accrueTimeFees` (`mgmtOwed`) | Accepted: Solidity starts a local at zero, and the code relies on that. The structs are filled field by field, and `d0`, `d1` and `mgmtOwed` stay zero when nothing moves |
| `divide-before-multiply` | 1: `ssAMMHook.settleRent` | Accepted: the payout floors to 6 decimals and the remainder stays with the holder, as the code comment says |
| `unused-return` | 12 tuple reads that drop components: `canCall` (4), `vaultLiquidity` (3), `getSlot0` (2), `proofRequests`, `Math.mul512`, the `removeDepth` read in `MetaVifi._raise` | Accepted: each reads only the components it needs |
| `unused-return` | 5 `poolManager.initialize` calls in `ViFiFactory` | Accepted: the call returns the tick, which nothing uses |
| `unused-return` | 3 `approve` calls in the `SusdsAdapter` and `ERC4626Adapter` constructors | Accepted: USDC and sUSDS are fixed tokens that return true on success |
| `unused-return` | 7 `return Lib.fn(...)` forwards in `MetaVifi`: `GuarantorLib.removeLiquidity`, `GuarantorLib.claimBook`, `VARQLib.forward`, `AirlockLib.removeDepth`, `CoreLib.splitFee`, `AycLib.status`, `WaterfallLib.impairmentResidual` | Accepted: the wrapper returns the library result to its caller |
| `unused-return` | 8 calls made for their effect: `VifiKeeper._createCurrency` (`addLiquidity` shares go to the Issuer), `OracleZk` (`poke`, the gate records its own verdict), `VARQHook` (`settle`), `VifiUSDC._markBeforePricing` (`markYield` books the gain), `ERC4626Adapter` (`deposit`, `withdraw`), `SusdsAdapter` (`swapExactIn`, `swapExactOut`, bounded by `minOut` and `maxIn`) | Accepted: the caller needs the effect and not the number |
| `unused-return` | 1: `WaterfallLib.absorbStage` in the raise (the call now sits in `TerminationLib.raise`) | Accepted: the function returns `need - remaining`, which is smaller than `need` when a stage lacks funds, but the call is made with `realized`, the dollars the pulls just put into the live hubs. A hub holds at least what was pulled into it, so the stage takes all of `realized` and `taken` always equals it. A check could never fire, so none is added. `test_record_theRaiseWritesTheHubDownByExactlyWhatItRaised` and its fuzz show the hub ends where it started, both when the pools raise the whole need and when they fall short |

## Low

| Detector | Results | Disposition |
|----------|---------|-------------|
| `timestamp` | 19: pause and epoch checks in `MetaVifi`, `ViFiLens`, `VifiUSDC` and `ssAMMHook`; staleness and rate-window checks in `OracleGate` and `OracleZk` | Accepted: the protocol is time based (epochs, pause deadlines, oracle staleness, the `tau` lock). A validator can skew a timestamp by seconds only |
| `events-maths` | 4: `drawFloat`, `releaseFloat`, `accrueManagerFee`, `registerCurrency` | Fixed (issue #322): `FloatDrawn`, `FloatReleased` and `ManagerFeeAccrued` in `ICustodian`, and `CurrencyRegistered` in `IRegistry`. No other event carried what these doors change |
| `events-maths` | 2: `putFloat`, `reserveFloat` | Accepted: the only caller is the vault, and the same transaction emits the vault's `Deposit` (its `assets` is the `putFloat` amount) and `EpochFunded` (its `assets` is what `reserveFloat` reserved). An event on the core would repeat them |
| `events-maths` | 1: `requestRemoveLiquidity` | Fixed (issue #238): `CooldownInitiated` in `IGuarantor`, emitted from `GuarantorLib.requestRemoveLiquidity` |
| `reentrancy-events` | 3 in `VifiUSDC`: `_settleDeposit`, `_deliver`, `_fund` | Accepted: reached only through `nonReentrant` entries |
| `reentrancy-events` | 2: `VARQHook._beforeSwap`, `ssAMMHook._pullLegs` | Tracked: issue #56 |
| `reentrancy-benign` | 2 in `VifiUSDC`: `_fund`, `_prepareDeposit` | Accepted: reached only through `nonReentrant` entries |
| `shadowing-local` | 1: `y` in `ssAMMMath.d` shadows the function `y` | Tracked: issue #309 (the compiler warning at `ssAMMMath.sol:28`) |
| `shadowing-local` | 3: `oR`, `eU`, `cU` in `IViFiLens` | Fixed (issue #322): the returns are now `rate`, `amount` and `purse`. The selectors do not change |
| `missing-zero-check` | 2: `ssAMMHook.bindCurrency` (`metaVifi_`), `VifiKeeper` constructor (`_governance`) | Fixed (issue #322): `ssAMM__ZeroMetaVifi` and `Keeper__ZeroGovernance`. A zero `metaVifi_` would leave the hook reading as unbound, so the pool's initializer could bind it again. The keeper's governance is immutable with no setter, so a zero value would leave every governed door unreachable |
| `missing-zero-check` | 2: `ViFiFactory` (`vpammHook_`), `vpAMMHook` constructor (`_metaVifi`) | Accepted: the factory constructor already refuses a zero `vpammHook_`, because `_checkHookPermissions` compares the address bits with the four the hook needs and zero has none (`Factory__HookPermissionsMismatch`). A hook built for a zero core fails closed, since its `beforeInitialize` reads the core, and the factory constructor refuses it (`Factory__vpAMMHookMetaVifiMismatch`). `test_factoryRefusesAZeroDoor` and `test_factoryRefusesADoorBuiltForNoCore` pin both |
| `calls-loop` | 3: `VifiUSDC._dischargeDust` calls `releaseFloat` on the core inside a loop, reached from `redeem`, `withdraw` and `clearDust` | Accepted: `clearDust` stops at `MAX_DUST_CLEAR` (32). The other loop walks the controller's own epoch list. The call goes to the core |

## Informational and Optimization

| Detector | Results | Disposition |
|----------|---------|-------------|
| `naming-convention` | 10: the leading-underscore arguments of `VifiUSDC.setFees` and `setEpochTiming`, the contracts `vpAMMHook`, `ssAMMHook` and `ssAMMMath`, and the event `ssAMMSwept` | Accepted: `AGENTS.md` sets the naming rules, and the `ssAMM` and `vpAMM` names are the protocol's own words |
| `missing-inheritance` | 3: `MetaVifi` and `VifiKeeper` do not inherit an interface they match | Tracked: PR #287 splits the core interface, and issue #221 adds the keeper and factory interfaces |
| `costly-loop` | 2: `VifiUSDC._closeEpoch` writes `settlementEpoch` | Accepted: the callers are bounded as in `calls-loop`, and the write happens once per closed epoch |
| `assembly` | 1: `OracleZk._verify` | Accepted: one memory-safe block that passes on the verifier's revert data |
| `low-level-calls` | 1: `OracleZk._verify` | Accepted: a plain CALL to the Reclaim verifier, which is not `view`. The code comment gives the reason, and the print is stored before the call |
| `unused-state` | 1: `Q96` in `MetaVifi` | Fixed (issue #322): the constant is removed |
| `constable-states` (Optimization) | 1: `MetaVifi.adapter` | Accepted: the slot is deprecated and reserved on purpose, so the storage layout stays. The NatSpec says so |
