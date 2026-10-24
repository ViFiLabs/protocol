# Reentrancy and CEI plan

Plan for [issue #222](https://github.com/ViFiLabs/protocol/issues/222). It reads `src/` at the head of [PR #291](https://github.com/ViFiLabs/protocol/pull/291), commit `bc3fd31`. The net change of this PR is this file and `test/ReentrantRwaFiat.t.sol`, which tests F1 and F12 with a hostile rwaFiat token. The code change in its history (a guard on `syncTheta`) is reverted, for the reason in F1.

## Rule for this plan

Add protection only where an attack is real. Each site gets one of three tiers.

- **High**: untrusted code runs while the protocol state is half written, and a re-entry can move value or break an invariant. Fix it.
- **Medium**: the same path exists, but another control blocks it today, or only a read goes wrong. Add the guard for prudence if it costs one transient slot and changes no behavior.
- **Low**: the callee is trusted, the caller has a role, the state read is consistent, or the effect is only an event. Do not change the code. Write down the reason.

No High or Medium site is confirmed. The two sites that looked worst (F1 and F12) were tested with a hostile token and are Low. Everything else is Low by reading the code.

## Who can run code during a call

| Source | Trusted? | Where it runs |
|--------|----------|---------------|
| rwaFiat token | No. The Issuer picks it. `ViFiFactory` only refuses USDC. | Transfers in `addLiquidity`, `removeLiquidity`, `claimBook`, `sweepssAMM`, `claimFiat`, and the Permit2 pull in `VifiKeeper._pullIssuer` |
| Caller of `expansion` or `contraction` | Partly. A router reaches the core through `VARQHook`, and the hook only takes the input. A direct caller inside its own lock gets `varqCallback` itself. | The payment callback in `VARQLib.collect` |
| AYC venue and adapters | Semi. The Curator admits each one. | `_makeDeliverable`, `deployIdle`, `markYield` |
| Oracle verifier | Semi. Governance binds it. | `OracleZk._verify` |
| USDC, FT, RT | Yes. USDC has no hooks. FT and RT are first-party. | All token moves |

The rwaFiat token is the only source that is both untrusted and able to run arbitrary code at will. It drives most findings below.

## What protects the code today

- One shared transient `nonReentrant` on 22 doors of `MetaVifi`, on `BaseAYCAdapter.deposit` and `withdrawExact`, on the `VifiUSDC` entries that move assets (the list is in `docs/slither-triage.md`), and on `OracleZk.publishRate`.
- `inLock` on `expansion` and `contraction`. It keeps the payment callback out of the doors `VifiKeeper` reaches.
- `nonReentrantView` on `nav()` and `vaultLiquidity()`. These are the two reads that price a vault share.
- Hook doors admit only the core: `vpAMMHook`, and the `ssAMMHook` liquidity and rent doors.

## Findings

| Id | Site | Path | Tier | Action |
|----|------|------|------|--------|
| F1 | `MetaVifi.syncTheta` | An ssAMM swap can run while a core door is open: a hostile rwaFiat swaps from inside a keeper door, or a direct caller swaps inside its `varqCallback`. The swap ends in `syncTheta`, which has no guard. Theta reads FT supply, the vpAMM `Y_F`, `Z_F` and the ssAMM reserves. In `expansion` the callback runs after every effect, so those inputs are the final ones. In `contraction` it runs before any effect on supply or pool, so they are the pre-exit ones. In the keeper doors the ssAMM reserves are written before the legs move, and each door ends with its own `_syncTheta`. Each reading is a real state and not a half-written one. | Low | None. A guard was tried and reverted: it cost 41 bytes and 439 gas per ssAMM swap, it brought `MetaVifiHarness` to 24,553 of 24,576 bytes, and it stopped a direct caller from swapping the ssAMM in its callback. Tested: `test_ssammSwapInsideAPayout_matchesTheSwapAfterIt` sells rwaFiat from inside a Guarantor payout. The swap output, the reserves, theta and the payout all equal the control, where the same sale runs after the door. |
| F2 | `MetaVifi.registerCurrency` | It debits `aU`, mints FT and RT, and adds vpAMM liquidity. It publishes `currencies[id]` last, on purpose. Its own comment marks re-entry at the same id as open. Only the factory can call it. No untrusted code runs inside it: the callees are first-party tokens, the vpAMM hook and USDC. | Low | None. A guard costs 41 bytes, and with the F1 guard it took `MetaVifiHarness` over the 24 KB limit (24,593 against 24,576). |
| F3 | `navL`, `maxDraw`, `deployableFloat`, `currency`, `ViFiLens` reads, ssAMM `reserves` and `claimableRent` | A read inside a callback sees a half-written state. | Low | None. The reads that price a vault share are already guarded. Re-check the on-chain consumers before closing. If one prices value from `navL` or `maxDraw` inside a callback window, move it to Medium. |
| F4 | `GuarantorLib.sweep` | `c.zF` is booked after the hook pays the Issuer in rwaFiat. The door is `nonReentrant`. | Low | None. |
| F5 | `contraction` payout | The venue call runs before `_bookFriction`. `inLock`, `nonReentrant` and `onlyMetaVifi` on the adapter block every re-entry. | Low | None. |
| F6 | `pushToHub`, `pullFromHub`, `deployHubToHeadroom`, `setOtc*`, `pause`, `cosignTermination`, setters, `listAdapter`, `delistAdapter` | Role-gated, and they make no call to untrusted code. The `reentrancy-no-eth` lint on `pause`, `pushToHub` and `pullFromHub` comes from delegatecalled libraries. | Low | None. |
| F7 | `requestRemoveLiquidity` | Role-gated. It moves no token. | Low | None. |
| F8 | `VARQHook._beforeSwap`, `vpAMMHook` | The hook holds no state. It emits an event after a call. | Low | None. |
| F9 | `VifiUSDC` | The asset-moving entries are guarded. Its reads of the core go through `nav()`, which refuses to answer inside a core door. [`docs/slither-triage.md`](slither-triage.md) already accepts the `reentrancy-no-eth` and `reentrancy-events` results. | Low | None. |
| F10 | `OracleZk.publishRate` | The print is stored before the verifier call, and the door is guarded. | Low | None. |
| F11 | `inLock` before `nonReentrant` on `expansion` and `contraction` | The `non-reentrant-not-first` lint asks for the guard first. The NatSpec promises `NotInLock` before anything else. | Low | Keep the order. Record the reason at the lint site. |
| F12 | `VifiKeeper._pullIssuer` (added by PR #291) | The Issuer's rwaFiat moves through Permit2 after `registerCurrency` and before `addLiquidity`, with the core guard free. A hostile rwaFiat can run code in that window. The first guess was that `navL` reads high there. | Low | None. Tested: `test_permit2Window_vaultPriceMatchesTheFinalPrice`. Inside the pull, `navL` and the vault share price equal their final values. A vault deposit from the hostile token reverts with `AlreadyUnlocked`, because the keeper's lock is open. |

CEI result: no door needs a reorder. The late writes found (`registerCurrency` publish, `sweep` booking of `zF`, `_bookFriction` after the venue call) are deliberate. A guard or a role gate covers each one.

## Plan

Each step is one PR unless said otherwise.

1. **Pin today's behavior with tests. No `src/` change.**
   - Done for two paths in this PR: a hostile rwaFiat in the Permit2 pull (F12) and in a Guarantor payout (F1). `HostileFiat` and `SsammSeller` in `test/ReentrantRwaFiat.t.sol` are the reusable mocks.
   - Still to do: the same token in `addLiquidity`, `claimBook`, `sweepssAMM` and `claimFiat`, with a call to every guarded and unguarded door and to the reads in F3. Guarded doors must revert.
   - Still to do: one direct caller of `expansion` that tries the same calls inside `varqCallback`.
   - Known limit of any hostile rwaFiat: it can break the settlement of its own pool. A callback that calls `sync` and `settle` during the PoolManager's own settle makes the lock end with `CurrencyNotSettled`. That reverts the transaction and takes no funds. A hostile token can also mis-state its own balances, so the Curator's admission of each rwaFiat stays the control.
2. **Nothing open.** F12 was the one candidate for a real change, and the test cleared it.
3. **Narrow the guard as [issue #222](https://github.com/ViFiLabs/protocol/issues/222) asks.** Add the expected-balance book and make `collect` credit only an increase the book cannot explain. Then keep the guard on a door only for a reason other than the balance diff. Doors that move rwaFiat or call a venue keep it. This is the largest step, so it may split into its own PRs. Measure the bytecode in each PR. `MetaVifiHarness` has 64 bytes of room.
4. **Settle the lint results.** There are 35 reentrancy results in `src/` (17 `reentrancy-no-eth`, 18 `reentrancy-events`) and 6 `non-reentrant-not-first`. Map each to a row above. Fix none by reordering. Record the Low ones in `docs/slither-triage.md` or at the site with a reason.
5. **Update the docs.** Change the reentrancy claims in `AUDIT_READINESS.md` and the tracked rows in `docs/slither-triage.md` that point at [issue #56](https://github.com/ViFiLabs/protocol/issues/56).

## Out of scope

- The vault vertical's own entry points ([issue #196](https://github.com/ViFiLabs/protocol/issues/196) to [issue #203](https://github.com/ViFiLabs/protocol/issues/203)).
- The venue pull watermark ([issue #219](https://github.com/ViFiLabs/protocol/issues/219)).
- Non-reentrancy lint classes (`unused-return`, `calls-loop`, `unsafe-typecast` and others).
- A change to the rule on which tokens an Issuer may use as rwaFiat.

## Open questions

- Does any on-chain consumer read `navL` or `maxDraw` from inside a callback window? The answer decides whether F3 stays Low.
