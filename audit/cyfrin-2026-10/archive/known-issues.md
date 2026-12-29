# Known Issues

Bugs the ViFi team has already found and recorded as GitHub issues on [ViFiLabs/protocol](https://github.com/ViFiLabs/protocol/issues). Findings that match one of these are **known issues**.

- **Audit commit:** `47de00c20c0dd0d2edfaeb6c97486f93c03e00c9` (`main` on 2026-10-27). `AUDIT_READINESS.md` pins `ba7913f`; the commits between the two change docs only, nothing under `src/`.
- **Snapshot taken:** 2026-10-31, from all 207 issues (open and closed).
- **Selection:** open issues whose title starts with `fix`, or labelled `bug` / `security-bug`, or carrying a `severity:` label. Section 3 adds open `feat` issues that describe a known weakness the code does not yet defend against. Section 4 lists bugs already closed before the audit commit.
- `AUDIT_READINESS.md` section 8 says "open GitHub issues on this repository are known issues", but only summarises a few of them. This file lists them in full.

Severity is the client's own label where there is one; "—" means the issue has no severity label.

## 1. Open security bugs (`security-bug` / `Audit-*`)

| # | Severity (client) | Area | Title |
|---|---|---|---|
| [#372](https://github.com/ViFiLabs/protocol/issues/372) | High | vault | A same-transaction swap bracket mints vault shares below NAV, past the launch fees |
| [#330](https://github.com/ViFiLabs/protocol/issues/330) | High (Audit-H01) | vault | Measure what a redeemer gains by bracketing `fulfillEpoch` |
| [#374](https://github.com/ViFiLabs/protocol/issues/374) | Medium | core | A swap earlier in the transaction lowers the termination rate lock, and the vault pays |
| [#375](https://github.com/ViFiLabs/protocol/issues/375) | Medium | core / oracle | A proof holder fills OTC on both sides of its own oracle print, and the hub pays |
| [#331](https://github.com/ViFiLabs/protocol/issues/331) | Medium (Audit-M01) | vault | Claim the ERC-7575 interface id |
| [#332](https://github.com/ViFiLabs/protocol/issues/332) | Medium (Audit-M02) | vault | Keep an exit-fee change away from queued requests |
| [#376](https://github.com/ViFiLabs/protocol/issues/376) | Low | ayc | Emptying a venue with an unmarked loss erases the loss and freezes the vault |
| [#334](https://github.com/ViFiLabs/protocol/issues/334) | Low (Audit-L01) | vault | Reject a zero controller in `requestRedeem` |

### #372 — Deposit bracket mints vifiUSDC below NAV (High)
`VifiUSDC` prices `deposit`, `mint` and `fulfillEpoch` from `MetaVifi.nav()`, which marks each vpAMM position at live slot0 `rho` (`WaterfallLib._marks`, `CoreLib.rho`). An expansion before and a contraction after a deposit, in one transaction, lowers NAV by up to ~138 bps and costs ~1 raw USDC at launch config (gamma = 0, vpAMM fee 0). The 25 + 25 bps vault fees do not cover it. Measured: a 100k bracketed deposit cost an honest 199.5k LP 927.82 USDC; the attacker netted +426.12 USDC after fees. Repeatable every epoch, on every currency, no role needed, flash-loanable.

### #330 — Redeemer brackets `fulfillEpoch` (High, Audit-H01)
`fulfillEpoch` is permissionless and strikes `pE` from live NAV. A redeemer can expand (raise NAV), fulfil, then contract. At gamma = 0 the bracket costs only the exit fee the redeemer owes anyway. The issue is a task to measure the net gain; severity stays High until measured. Related design issue: #228 (restrict `fulfillEpoch` to a keeper). Same root cause as #372 (spot-priced NAV).

### #374 — Termination rate lock set from manipulated spot (Medium)
`_runTermination` locks `D = pR + rho` once, with `rho` from slot0. An expansion in an earlier lock of the same transaction lowers `D` just before `VifiKeeper.enforceTermination` writes it; every FT claim is then paid out of the vault's release at the lowered rate (`TerminationLib.terminate` L244-245). #234 / #276 closed the cross-lock straddle for the theta read only. ~0.84% of provision per termination at a 5% premium, 8.7% at 50%. Permissionless, flash-loanable; the Issuer can engineer the precondition via its own exit.

### #375 — OTC fill on both sides of a fresh oracle print (Medium)
`OtcLib` prices forward (L148) and reverse (L245) at `rateSource.rate(ccy) + premiumLimit`, no spread. `OracleZk.publishRate` / `OracleGate.poke` accept a print mid-transaction. Attack: expand (forward fill at `oR_old + L`), publish the new genuine print, contract (reverse fill at `oR_new + L`). The hub (vault capital) pays `usdIn * ((oR_old + L)/(oR_new + L) - 1)` per print. `OtcLib.setLimit` checks only `> 0` and `<= uint128.max`. Needs OTC on and a downward print larger than the premium. The OTC design itself is still open (docs#154).

### #331 — ERC-7575 interface id not claimed (Medium, Audit-M01)
ERC-7540 requires `supportsInterface(0x2f0a18c5)` to return true. `VifiUSDC.supportsInterface` (L772) returns false for it, though every selector is implemented. Integrators that check the id reject the vault.

### #332 — Exit-fee change applies to queued requests (Medium, Audit-M02)
Requests are irrevocable, but `setFees` has no delay and `fulfillEpoch` charges the exit fee in force at fulfilment. A raise from 25 bps to the 100 bps cap hits shares already queued. `setEpochTiming` already guards open epochs; the exit fee does not.

### #376 — Emptying a venue erases an unmarked loss and freezes the vault (Low)
When a payout pulls a venue to zero principal, `AycLib.fund` (L205-210) zeroes `marked[venue]` even if the venue holds an unmarked loss. `WaterfallLib._markLoss` (L127) can then never book it, `MetaVifi._raise` refuses while `residual <= vaultClaim`, and `vaultLiquidity` reports `lossMarked = false`. `deposit`, `mint` and `fulfillEpoch` revert `Vault__LossNotMarked` until other yield or a donation fills the gap. A 1-raw-unit ERC-4626 rounding residual is enough. Any payer through `_makeDeliverable` (contraction, vault claim, `claimRent`, `claimFiat`) can trigger it after a real venue loss and before anyone calls `markYield`.

### #334 — Zero controller in `requestRedeem` (Low, Audit-L01)
`requestRedeem` accepts `controller == address(0)`; `_authorized` can never pass for it, so the claim is uncollectable, the epoch never closes, and its reservation and part of `outstandingObligation` stay locked. Only the share owner can cause it.

## 2. Open functional bugs (`fix(...)` / `bug`)

| # | Priority (client) | Area | Title |
|---|---|---|---|
| [#298](https://github.com/ViFiLabs/protocol/issues/298) | Medium | vault | Previews add the whole venue value, not its unmarked gain |
| [#285](https://github.com/ViFiLabs/protocol/issues/285) | Medium | vpamm | A Uniswap protocol fee on the vpAMM moves R and F out of custody |
| [#259](https://github.com/ViFiLabs/protocol/issues/259) | — | core / ayc | A payout refuses over venue rounding once the unreserved float is exhausted |
| [#316](https://github.com/ViFiLabs/protocol/issues/316) | — | ayc | A venue that returns fewer than 32 bytes reverts its caller |
| [#84](https://github.com/ViFiLabs/protocol/issues/84) | Medium (stale) | ayc | Recognition-preserving divest accounting |
| [#278](https://github.com/ViFiLabs/protocol/issues/278) | Low | core / factory | The factory admits a hook on the getters it reports about itself |
| [#277](https://github.com/ViFiLabs/protocol/issues/277) | Low | ssamm | Anyone can bind a newly mined ssAMM hook before the factory opens its pool |
| [#265](https://github.com/ViFiLabs/protocol/issues/265) | Low | core / vpamm | P7 re-opens a drained vpAMM pool at its stale price |
| [#373](https://github.com/ViFiLabs/protocol/issues/373) | Low (body says Informational) | core | Exact-in contraction still reverts `ExerciseShortfall` by 1 wei on low-rate currencies |

### #298 — Vault previews double-count venue value
`VifiUSDC._previewNav` reads the venue watermark through `core.adapter()` (VifiUSDC.sol L461), a slot deprecated by PR #260 and always `address(0)`. The preview adds every venue's full value on top of `liveNav()`, which already counts it. Example: 1,000 USDC in vault, 500 in a venue → `previewDeposit(100e6)` returns 66.67 shares vs 100 minted. Previews stay on the safe side but break EIP-4626 "as close to" accuracy.

### #285 — Uniswap protocol fee on the vpAMM
The vpAMM assumes fee 0 and core-only trading. Base's PoolManager fee controller exposes permissionless `triggerFeeUpdate(PoolKey)` / `collect`; it prices a hooked pool at 0 today, but a policy flag or `setPoolOverride` can switch it on, and no hook can refuse it. Then RT and FT fees leave custody to the TokenJar: RT becomes redemption supply outside the protocol, FT becomes unbacked circulating `W_F`, and the fee-0 exit maths (`VARQMath`, `ExitMath`) quote high. Termination's `X_R = 0` (`TerminationLib.sol:83`) may not hold. Policy ruling still open.

### #259 — Payouts revert on venue rounding when unreserved float is zero
`_bookFriction` reverts `FrictionExceedsFloat` once `A_U - A^res_U` cannot absorb venue friction. With float fully reserved for a fulfilled epoch, or drawn to zero, one raw unit of PSM3 rounding blocks `claimRent`, `claimFiat`, `contraction`, `collectManagerFee`, `drawFloat` and `deployIdle`. Canon says the Vault should continue down `A_U -> H_U -> Q_U -> C_U`; code stops at `A_U`. Related caveat in `AUDIT_READINESS.md` §8 (Morpho `maxWithdraw`, `VenueCannotPay`).

### #316 — Short return data from a venue bricks callers
`AycLib` reads venues with `try ... returns (uint256)` (`_answer`, `read`, `_withdrawableNow`, `fund`). ABI decoding happens outside the `try`, so a venue returning < 32 bytes reverts the caller instead of reaching `catch`. One such venue blocks every mark, `aycStatus` read and payout that reaches it — the exact failure the silent-venue rule (#115) is meant to contain.

### #84 — Divest realises unmarked yield (stale)
Divesting a yield asset at the live venue rate realises yield the book has not marked; recognition-preserving accounting is a stated prerequisite for the settlement divest. Unrecognised yield can silently enter liquid USDC. Marked stale by the client; check whether the current divest path still has it.

### #278 — Factory trusts a hook's self-reported getters
`ViFiFactory` (L293-294, L450-456) and `AirlockLib` (L75-87) admit VARQ / ssAMM / vpAMM hooks on permission bits plus self-reported `metaVifi()`, `usdc()`, `poolKey()`. A look-alike contract mined at the right address bits passes. A careless or compromised Curator could register a VARQ hook returning a `(+in, 0)` delta that keeps every swap's input. No `extcodehash` / factory-CREATE2 check.

### #277 — ssAMM hook initialize front-run
`ssAMMHook._beforeInitialize` (L246-258) accepts any sender. Anyone can initialize a junk key naming a freshly mined hook, binding it and making the factory's own initialize revert `AlreadyInitialized`. Repeatable DoS on currency admission; no funds at risk. `VARQHook` and `vpAMMHook` already restrict to the bound factory.

### #265 — P7 re-opens a drained vpAMM pool at stale price
Canon: once `X_R = 0`, P7 parks the whole mint and never opens a pool. `AirlockLib.pushvpAMM` (L146-150) only returns early when the offered slice buys zero liquidity; a v4 pool keeps slot0 after liquidity leaves, so P7 re-opens at the price it was drained at. The docblock (L133-136) claims the canon rule. Reachable only at exactly zero position liquidity.

### #373 — 1-wei `ExerciseShortfall` on exact-in contraction
In `VARQLib._exit` (L252-270), `ExitMath.optimalR` floors the root, the v4 exact-out buy rounds `fIn` up by up to 1 wei, and `required = mulDiv(optR, rate, 1e18)` has no tolerance. At low rates (TTD 6.8, BRL-like 5) ~1–10% of exact-in sizes revert short by exactly 1 wei. No funds at risk; affects routers that cannot adjust size. Follow-up to the closed #344.

## 3. Open known weaknesses tracked as `feat` / design issues

These are not filed as bugs, but each describes a gap an auditor could otherwise report.

| # | Area | What is known |
|---|---|---|
| [#351](https://github.com/ViFiLabs/protocol/issues/351) | oracle | `OracleGate` measures freshness from the signed claim time, not the source observation time. If the source stalls, new proofs stay fresh and the `tau_stale` fallback never starts. Severity Low (ZerodriftSec pre-audit). Also in `AUDIT_READINESS.md` §8. |
| [#228](https://github.com/ViFiLabs/protocol/issues/228) | vault | `fulfillEpoch` is permissionless, so a redeemer picks the strike block. Currently accepted with the entry/exit fees as mitigation (see #330, #372). |
| [#319](https://github.com/ViFiLabs/protocol/issues/319) | ayc | No move budget on the collateral mark: one `markYield` can book any gain the ceiling allows, and `fulfillEpoch` prices it in the same transaction. |
| [#318](https://github.com/ViFiLabs/protocol/issues/318) | ayc | A permanently silent venue stays priced at its watermark after `freezeWindow`; its loss shifts to holders who stay, up to its exposure cap. No write-down path. |
| [#317](https://github.com/ViFiLabs/protocol/issues/317) | ayc | Venue calls forward 63/64 gas and `fund` copies the whole revert payload; a gas-burning venue makes every mark, termination and exit ~64x more expensive. |
| [#184](https://github.com/ViFiLabs/protocol/issues/184) | core | Impairment past `vaultClaim + capacityTotal` is not absorbed through Beta and the fiat write-down (stages 4-5); `markYield` reverts `ForcedRealizationRequired` and the shortfall is stuck. |
| [#186](https://github.com/ViFiLabs/protocol/issues/186) | core | `_runTermination` drops the mark's shortfall silently; no event logs it. |
| [#44](https://github.com/ViFiLabs/protocol/issues/44) | guarantor / ssamm | `removeLiquidity` and `claimBook` pay FT and rwaFiat in one `_moveLegs` call, so a frozen / blacklisting rwaFiat strands the FT leg too. |
| [#237](https://github.com/ViFiLabs/protocol/issues/237) | hooks | `VARQHook` and `ssAMMHook` emit `HookSwap` amounts both positive, against the `IHookEvents` signed convention. |
| [#238](https://github.com/ViFiLabs/protocol/issues/238) | guarantor | Guarantor liquidity moves do not log the owner or shares changed. |

Other open process items in `AUDIT_READINESS.md` §15 (not bugs): #56 reentrancy/CEI review not merged, #307 mainnet role holders and delays unset, #309 compiler warnings / `forge lint`, #311 / #221 missing NatSpec, #322 Slither findings needing `src/` changes, #341 stateful invariant suite waived until after the audit.

## 4. Bugs already fixed before the audit commit

All of these were closed as completed before the audit commit (latest close 2026-10-26). Useful as regression targets: check that each fix holds and that siblings of the same root cause are covered (#373 and #374 are both such siblings).

| # | Title |
|---|---|
| [#350](https://github.com/ViFiLabs/protocol/issues/350) | fix(core): a global pause does not toll a currency's cure window |
| [#347](https://github.com/ViFiLabs/protocol/issues/347) | fix(vault): the funding guard reads the vault binding from the deploy record |
| [#344](https://github.com/ViFiLabs/protocol/issues/344) | fix(core): exact-in contraction reverts ExerciseShortfall once the vpAMM prices R below one F |
| [#336](https://github.com/ViFiLabs/protocol/issues/336) | fix(core): the Issuer funds the 10% genesis USDC leg, not the vault float |
| [#333](https://github.com/ViFiLabs/protocol/issues/333) | Audit-M03: fix(vault): make maxRedeem report only what a claim can pay |
| [#276](https://github.com/ViFiLabs/protocol/issues/276) | fix(core): a swap in another lock can push theta under the floor and close a healthy currency |
| [#275](https://github.com/ViFiLabs/protocol/issues/275) | fix(core): nav reads low inside a contraction's callback, so an epoch can be struck there |
| [#273](https://github.com/ViFiLabs/protocol/issues/273) | fix(core): a terminated currency's marks and pR read no live pool state |
| [#266](https://github.com/ViFiLabs/protocol/issues/266) | fix(core): round the gamma fee toward the protocol |
| [#264](https://github.com/ViFiLabs/protocol/issues/264) | fix(core): the Vault's V_R(Z_R) share is stranded in a terminated currency's S_U |
| [#257](https://github.com/ViFiLabs/protocol/issues/257) | fix(ayc): the gain ceiling collapses with principal on a large withdrawal |
| [#252](https://github.com/ViFiLabs/protocol/issues/252) | fix(governance): sweep the deploy key's retained Yearn vault roles |
| [#250](https://github.com/ViFiLabs/protocol/issues/250) | fix(governance): bound the vpAMM fee and tick-spacing casts with SafeCast |
| [#249](https://github.com/ViFiLabs/protocol/issues/249) | fix(governance): detect and reuse an existing CREATE2 hook deploy instead of reverting |
| [#247](https://github.com/ViFiLabs/protocol/issues/247) | fix(governance): give each currency's hook deployment its own committed broadcast record |
| [#246](https://github.com/ViFiLabs/protocol/issues/246) | fix(governance): stop an unauthorized pool from consuming a currency's hook before admission |
| [#245](https://github.com/ViFiLabs/protocol/issues/245) | fix(governance): verify a proposed hook's CREATE2 address instead of its self-reported settings |
| [#234](https://github.com/ViFiLabs/protocol/issues/234) | fix(core): a swap in an earlier lock of the same transaction can still clear a theta breach |
| [#233](https://github.com/ViFiLabs/protocol/issues/233) | fix(vpamm): an outsider vpAMM swap can break the R-location invariant for good |
| [#219](https://github.com/ViFiLabs/protocol/issues/219) | fix(ayc): a venue pull larger than the yield watermark panics |
| [#192](https://github.com/ViFiLabs/protocol/issues/192) | fix(core): derive the currency id from the logical currency id, not the FT symbol |
| [#190](https://github.com/ViFiLabs/protocol/issues/190) | fix(core): restore the terminated skip in the loss ladder when claims land |
| [#189](https://github.com/ViFiLabs/protocol/issues/189) | fix(core): a momentary price wipes a standing theta breach, for about 212 wei |
| [#187](https://github.com/ViFiLabs/protocol/issues/187) | fix(core): a fully-claimed currency drives S_R to zero and panics navL protocol-wide |
| [#180](https://github.com/ViFiLabs/protocol/issues/180) | fix(core): let the impairment mark escalate instead of reverting |
| [#179](https://github.com/ViFiLabs/protocol/issues/179) | fix(core): assert the R location against an X_R ledger, not a PoolManager balance |
| [#178](https://github.com/ViFiLabs/protocol/issues/178) | fix(vpamm): navL() cannot be moved by an outsider's pool operation |
| [#176](https://github.com/ViFiLabs/protocol/issues/176) | fix(core): a permissionless vpAMM swap can permanently brick a currency's R-moving operations |

Script-only fix #292 (deploy-vifi signature) is out of scope. #75 (UDVT delta key) was closed as not planned and is a refactor, not a bug.
