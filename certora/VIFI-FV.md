# Formal Verification Report: ViFi

- Date: December 7th, 2026
- Audit Repo: https://github.com/Cyfrin/audit-2026-10-vifi
- Client Repo: https://github.com/ViFiLabs/protocol ([47de00c2](https://github.com/ViFiLabs/protocol/tree/47de00c20c0dd0d2edfaeb6c97486f93c03e00c9/src))
- Mitigation Commit: [36cde5ab](https://github.com/ViFiLabs/protocol/tree/36cde5ab050a03ce7069445e21ea63be1a0298a7)
- Author: [AlexZoid](https://x.com/alexzoid) ([Cyfrin](https://x.com/cyfrin) private formal verification engagement)
- Certora Prover version: 8.19.2
<!-- Audit Commit: d774e8a323f33cdd63b0b15c88f5481644bca555 -->

---

## Table of Contents

1. [Verification Scope](#verification-scope)
2. [Methodology](#methodology)
   - [Setup Scenes](#setup-scenes)
   - [Types of Properties](#types-of-properties)
   - [Types of Assumptions](#types-of-assumptions)
3. [Properties](#properties)
   - [MetaVifi](#metavifi)
   - [ERC4626Adapter](#erc4626adapter)
   - [SusdsAdapter](#susdsadapter)
   - [OracleGate](#oraclegate)
   - [OracleGate_LinkedOracleZk](#oraclegate_linkedoraclezk)
   - [OracleZk](#oraclezk)
   - [ssAMMHook](#ssammhook)
   - [MetaVifi_LinkedssAMMHook](#metavifi_linkedssammhook)
   - [VifiUSDC](#vifiusdc)
   - [ViFiFactory](#vififactory)
   - [VifiGovernance](#vifigovernance)
   - [SplitLeg](#splitleg)
4. [Real Issues](#real-issues)
5. [Reproducing the Results](#reproducing-the-results)
   - [Prerequisites](#prerequisites)
   - [Remote Execution](#remote-execution)
   - [Local Execution](#local-execution)
   - [Running the Suites](#running-the-suites)
6. [Source Modifications](#source-modifications)
7. [Resources](#resources)

---

## Verification Scope

ViFi brings emerging market currencies on chain: a swapper pays USDC for a currency's fiat-tracking token (FT), priced on an FX rate proven with Reclaim zkTLS proofs, and liquidity providers fund every currency through one vault share, vifiUSDC, whose USDC sits in one custody core, MetaVifi. The verification targets the contracts below, in solo scenes and in two joint scenes that run two of them together:

**Yield venue adapters**:

1. **ERC4626Adapter** ([`ayc/ERC4626Adapter.sol`](https://github.com/ViFiLabs/protocol/blob/36cde5ab050a03ce7069445e21ea63be1a0298a7/src/ayc/ERC4626Adapter.sol)): the core's adapter for an ERC-4626 vault, which deposits idle USDC, withdraws exact amounts and values the position with its gain capped.

2. **SusdsAdapter** ([`ayc/SusdsAdapter.sol`](https://github.com/ViFiLabs/protocol/blob/36cde5ab050a03ce7069445e21ea63be1a0298a7/src/ayc/SusdsAdapter.sol)): the core's adapter for Sky's sUSDS, which swaps USDC into sUSDS and back through Spark PSM3 within par bounds, on the same base, BaseAYCAdapter, and under the same cap.

**Oracle**:

3. **OracleGate** ([`oracle/OracleGate.sol`](https://github.com/ViFiLabs/protocol/blob/36cde5ab050a03ce7069445e21ea63be1a0298a7/src/oracle/OracleGate.sol)): the rate judge, which accepts a proven print only inside its deviation band, move budget, publication age and admitted rate range and never while a Curator reset waits, holds a print that moves the rate for an hour, and serves each currency's rate to the core.

4. **OracleZk** ([`oracle/OracleZk.sol`](https://github.com/ViFiLabs/protocol/blob/36cde5ab050a03ce7069445e21ea63be1a0298a7/src/oracle/OracleZk.sol)): the proof store, which verifies a Reclaim proof against the currency's bound request and the verifier's current epoch, and records only a print newer than the gate's newest accepted one, pending or live.

**Uniswap v4 hook**:

5. **ssAMMHook** ([`hooks/ssAMMHook.sol`](https://github.com/ViFiLabs/protocol/blob/36cde5ab050a03ce7069445e21ea63be1a0298a7/src/hooks/ssAMMHook.sol)): the StableSwap hook of each FT/rwaFiat pool, which keeps the Guarantors' reserve, share and rent ledgers.

**Core and vault**:

6. **MetaVifi** ([`MetaVifi.sol`](https://github.com/ViFiLabs/protocol/blob/36cde5ab050a03ce7069445e21ea63be1a0298a7/src/MetaVifi.sol)): the core, one custody contract with eight linked libraries, which holds the USDC float and every currency's ledgers and mints and burns FT and RT.

7. **VifiUSDC** ([`vault/VifiUSDC.sol`](https://github.com/ViFiLabs/protocol/blob/36cde5ab050a03ce7069445e21ea63be1a0298a7/src/vault/VifiUSDC.sol)): the liquidity providers' ERC-4626 vault share, with deposits at live NAV and ERC-7540 redemptions settled in epochs.

**Currency tokens**:

8. **FT and RT** ([`tokens/FT.sol`](https://github.com/ViFiLabs/protocol/blob/36cde5ab050a03ce7069445e21ea63be1a0298a7/src/tokens/FT.sol), [`tokens/RT.sol`](https://github.com/ViFiLabs/protocol/blob/36cde5ab050a03ce7069445e21ea63be1a0298a7/src/tokens/RT.sol), [`tokens/SplitLeg.sol`](https://github.com/ViFiLabs/protocol/blob/36cde5ab050a03ce7069445e21ea63be1a0298a7/src/tokens/SplitLeg.sol)): each currency's fiat-tracking and redemption tokens, one ERC-20 source, SplitLeg, that only the core mints and burns.

**Factory and governance**:

9. **ViFiFactory** ([`ViFiFactory.sol`](https://github.com/ViFiLabs/protocol/blob/36cde5ab050a03ce7069445e21ea63be1a0298a7/src/ViFiFactory.sol)): createCurrency, which registers a currency with the core only with the protocol's rate gate as its rate source, and seedAmounts, the factory's view that sizes the Issuer's genesis seed of a currency's ssAMM, its fiat from the currency's registered parameters and the rate recorded at registration, and its rwaFiat rounded up in the token's own units.

10. **VifiGovernance** ([`VifiGovernance.sol`](https://github.com/ViFiLabs/protocol/blob/36cde5ab050a03ce7069445e21ea63be1a0298a7/src/VifiGovernance.sol)): the wiring of the access manager every gated function of the core, the keeper and the vault answers to, OpenZeppelin's AccessManager with the protocol's five roles: the role tree, the delays, the appointees and the execution window a deployment starts from, the selector tables its three binders write once, and the Curator check; AccessManager's own relay and queue stay outside the verification.

**Joint scenes**:

11. **OracleGate** and **OracleZk** ([`oracle/OracleGate.sol`](https://github.com/ViFiLabs/protocol/blob/36cde5ab050a03ce7069445e21ea63be1a0298a7/src/oracle/OracleGate.sol), [`oracle/OracleZk.sol`](https://github.com/ViFiLabs/protocol/blob/36cde5ab050a03ce7069445e21ea63be1a0298a7/src/oracle/OracleZk.sol)): `OracleGate_LinkedOracleZk`, the gate and the proof store compiled together, a proof's record and the gate's poke in one transaction.

12. **MetaVifi** and **ssAMMHook** ([`MetaVifi.sol`](https://github.com/ViFiLabs/protocol/blob/36cde5ab050a03ce7069445e21ea63be1a0298a7/src/MetaVifi.sol), [`hooks/ssAMMHook.sol`](https://github.com/ViFiLabs/protocol/blob/36cde5ab050a03ce7069445e21ea63be1a0298a7/src/hooks/ssAMMHook.sol)): `MetaVifi_LinkedssAMMHook`, the core and the StableSwap hook compiled together, the hook reading and stepping the core's theta clock.

<div style="page-break-before: always;"></div>

---

## Methodology

Certora Formal Verification (FV) provides mathematical proofs of smart contract correctness by verifying code against a formal specification. Unlike testing and fuzzing which examine specific execution paths, Certora FV examines all possible states and execution paths.

The process involves crafting properties in CVL (Certora Verification Language) and submitting them alongside compiled Solidity smart contracts to the prover. The prover transforms the contract bytecode and rules into a mathematical model and determines the validity of rules.

### Setup Scenes

A scene is the set of contracts the prover compiles for one verification run. Each is present as **real** bytecode or as a model: a **CVL model**, a stand-in written in the specification language, or a small **Solidity model** where the neighbour must call back into the target or the target catches its revert; every target is real in the scene that verifies it (two source files run as patched copies, see Source Modifications).

A scene splits into a setup and the rules that run over it. The setup links the compiled contracts, sends each outgoing call to a model, a compiled neighbour or out of scope, or leaves it unresolved, and the prover then answers it with any value (for example the core's two reads of the vault, fees and eligibleUnstruckEpoch, in the core's own scene), and rewrites in CVL the internal functions the prover cannot analyse.

![Solo verification scenes](./assets/verification-scenes-solo.svg)

A **solo** scene compiles one target and models every neighbour; it carries whatever valid state that target's storage admits, and every property that needs no second contract.

![Joint verification scenes](./assets/verification-scenes-joint.svg)

A **joint** scene compiles several contracts and links them, is named `A_LinkedB`, and executes the seam between them rather than modelling it. Where the core is one of them, two of its libraries are CVL models, WaterfallLib and AirlockLib's pool, depth and key-check functions, as the core's tag on the card says.

The setup also narrows: one symbolic currency id where the scene has that dimension, two for isolation rules, bounded sets where a property sums (token holders, currencies, yield venues), every loop unrolled to a fixed count. Each scene's section under Properties lists its own bounds.

### Types of Properties

Properties follow the five categories of the [official Certora methodology](https://github.com/Certora/Tutorials/blob/master/06.Lesson_ThinkingProperties/Categorizing_Properties.pdf), extended with ERC4626, Reachability, Reverts and Access Control. A **parametric** category is checked against every external function of the scene, including ones added after the specification; the rest name the call they are about.

**Valid State** (parametric): system wide invariants that hold in every reachable state; once proven, other properties reuse them as preconditions through `requireInvariant`.

**Variable Transitions** (parametric): one storage variable at a time: snapshot it, run any external call, then assert it moved only as its own law allows, or not at all.

**State Transitions** (parametric): the moves between valid states: how a valid state may change and in what order.

**High Level**: a whole operation or a pair of them: what a call must leave untouched, which effects travel together, and which of them reverse. A property that every function must respect is a transition, not high level.

**Unit Tests**: the exact result of one named computation: the storage a setter writes, the value a view or one of the protocol's own math libraries derives, and the direction it rounds.

**ERC4626**: the vault share's EIP-4626 conformance where ViFi follows it; Reverts checks the ERC-7540 redemption previews.

**Reachability**: `satisfy()` witnesses that each workflow executes and takes effect in its scene's setup. A witness may sit at a parameter value the deployment refuses, or at books no run of the code produces; proofs cover those states too.

**Reverts**: exactly when a call must fail and when it must not, so a caller is neither denied a legitimate operation nor slipped past a guard.

**Access Control** (parametric): for each piece of state, the callers that may move it.

Whatever its category, a rule that proves nothing reads the same as one that proves something; a rule is therefore also checked against a focused break planted in the source, which it must reject. Those checks are not part of this report.

### Types of Assumptions

Each `require` or CVL model entry in a rule or a scene setup narrows what the prover explores, and its tag says why.

**SAFE**: excludes no reachable state, because it follows from the code or EVM semantics, restates what the scene already fixes, or holds in any realistic deployment (distinct pool keys hash to distinct pool ids).

**SCOPE**: fixes the extent of what is analysed, such as a scene's configuration or the flow a rule covers while sibling rules carry the others, and loses nothing inside it (two pinned currency ids standing for any two).

**UNSAFE**: a deliberate cut of execution paths that this scene does not account for, made for tractability, a tool limit, or a fact only another scene proves (the loops over currencies and yield venues bounded to two entries).

**TRUSTED**: excludes only what a trusted party or contract outside the scene prevents, such as a misconfiguration (the fee and gamma bounds the factory checks before it registers a currency with the core).

**ASSERT**: not an assumption but a stand-in, inside a CVL model or a scene setup, for a revert the modelled code performs (the check, inside the FT and RT model, that only the core mints and burns).

<div style="page-break-before: always;"></div>

---

## Properties

Every verdict below comes from the Certora Prover, the version named in the header. A property is every invariant and rule the suite states.

| Mark | Meaning |
|---|---|
| **Status** | where a status links, it links the configuration that runs its rule, or its restated form |
| <img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> | **Proved**: verified by the prover on this code, as written or restated for it |
| <img src="./assets/status/proved-narrowed.svg" alt="✅🔻" title="Proved on a narrowed scene" width="16" height="16"> | **Proved on a narrowed scene**: verified by one run at an input point the rule pins; the NOTE line above the rule names it |
| <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> | **Reserved**: written for this code but not decided on it in this engagement: no run yet, no finished or confirmed result, or a counterexample that rests on the verification setup; kept for a future engagement |
| <img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"> | **Timeout**: the prover reached its time limit on this code; counted as reserved |
| <img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> | **Violated**: fails on this code. A known issue beside it is still open; the word after an audit issue says why:<br>• acknowledged: the team acknowledged the issue<br>• acknowledged remainder: the part of a partially resolved issue the team keeps; the audit records it as acknowledged<br>• limit of the fix: a case the fix does not cover |
| <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> | **Fixed violation**: failed on the audited code, proved on this code; its issue stands beside it |
| <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> | **Violated before the fixes, not decided on this code**: failed on the audited code; its issue stands beside it |

★ one of the protocol's foundational guarantees, proved: solvency, custody, rate and price bounds, backing, access and redemptions

| Contract | Rules | <img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Proved | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Fixed | <img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Reserved |
|---|---|---|---|---|---|
| [MetaVifi](#metavifi) | 673 | 281 | 3 | 15 | 374 |
| [ERC4626Adapter](#erc4626adapter) | 43 | 35 | 0 | 2 | 6 |
| [SusdsAdapter](#susdsadapter) | 48 | 45 | 0 | 1 | 2 |
| [OracleGate](#oraclegate) | 149 | 124 | 0 | 0 | 25 |
| [OracleGate_LinkedOracleZk](#oraclegate_linkedoraclezk) | 45 | 35 | 2 | 0 | 8 |
| [OracleZk](#oraclezk) | 46 | 38 | 1 | 0 | 7 |
| [ssAMMHook](#ssammhook) | 156 | 96 | 0 | 3 | 57 |
| [MetaVifi_LinkedssAMMHook](#metavifi_linkedssammhook) | 69 | 13 | 1 | 0 | 55 |
| [VifiUSDC](#vifiusdc) | 306 | 266 | 10 | 5 | 25 |
| [ViFiFactory](#vififactory) | 16 | 7 | 0 | 0 | 9 |
| [VifiGovernance](#vifigovernance) | 21 | 19 | 0 | 1 | 1 |
| [SplitLeg](#splitleg) | 24 | 23 | 0 | 0 | 1 |
| **Total** | **1596** | **982** | **17** | **27** | **570** |

**Issues: 50 entries, by what the rules show on the fixed code**

| Verdict | What it means | Count | Issues |
|---|---|---|---|
| Fix confirmed | a rule that failed before the fix is proved now; for issue #46 within a limit of the fix, where one rule still fails | 21 | Issues: [#2](#issue-audit-2) [#5](#issue-audit-5) [#8](#issue-audit-8) [#16](#issue-audit-16) [#18](#issue-audit-18) [#19](#issue-audit-19) [#21](#issue-audit-21) [#22](#issue-audit-22) [#23](#issue-audit-23) [#24](#issue-audit-24) [#25](#issue-audit-25) [#26](#issue-audit-26) [#27](#issue-audit-27) [#32](#issue-audit-32) [#34](#issue-audit-34) [#37](#issue-audit-37) [#45](#issue-audit-45) [#46](#issue-audit-46) [#49](#issue-audit-49) [#56](#issue-audit-56) · Known issues: [#334](#issue-334) |
| Still violated, acknowledged or known | the team acknowledged the issue and kept the code, or it is a known issue still open; our rule fails as before | 12 | Issues: [#15](#issue-audit-15) [#17](#issue-audit-17) [#29](#issue-audit-29) [#42](#issue-audit-42) [#50](#issue-audit-50) · Known issues: [#44](#issue-44) [#277](#issue-277) [#316](#issue-316) [#318](#issue-318) [#319](#issue-319) [#331](#issue-331) [#332](#issue-332) |
| Still violated, acknowledged remainder | the issue is partially resolved; our rules fail on the part left or at a limit of the fix | 4 | Issues: [#10](#issue-audit-10) [#12](#issue-audit-12) [#39](#issue-audit-39) [#54](#issue-audit-54) |
| Rule not decided | we have a rule for the issue; its verdict on the fixed code, or its confirmation, is not in yet | 13 | Issues: [#11](#issue-audit-11) [#14](#issue-audit-14) [#30](#issue-audit-30) [#31](#issue-audit-31) [#36](#issue-audit-36) [#43](#issue-audit-43) [#47](#issue-audit-47) [#55](#issue-audit-55) · Known issues: [#265](#issue-265) [#278](#issue-278) [#373](#issue-373) [#375](#issue-375) [#376](#issue-376) |
| **Total** | | **50** | 37 audit issues and 13 known issues |

Of the 999 properties proved on the fixed code (982 proved and 17 fixed in the table above), 141 assume a valid-state invariant not yet proved there (104 invariants).

### MetaVifi

- **External functions**
  - Swap functions: single-call; 46 expansion, 17 contraction invariants
  - Variants run mark, loss, termination functions; baselines cut
  - Twenty transition rules are not run in variants
  - First registration cut; two transition rules run registerCurrency
  - Other transition rules skip registrations
  - Later registrations: any-id invariants, genesis configuration runs registration
- **Scope**
  - One registered currency, except two-currency rules
  - Two stand-in venues; others empty
  - OTC desk forward fill at expansion unchecked
  - Depth removal write-free; some invariants unchecked there
  - Hub moves filtered from one two-currency invariant
  - Set-once setters revert from valid state: SanityFail expected
  - Five revert rules keep both gas caps
  - One of them excludes keep-cap value
  - One slice harness keeps both gas caps
- **Models**
  - Math libraries summarized
  - AirlockLib, WaterfallLib write-free 128-bit models, key checks cut
  - VARQMath, ExitMath sizing free but deterministic per input
  - High-level slices: harnesses over the real libraries
  - ssAMMHook model: own ledger facts assumed, refusals dropped
  - VARQ payer, PoolManager as refusal-dropping models
- **Premises**
  - [Known issue #376](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#376--emptying-a-venue-erases-an-unmarked-loss-and-freezes-the-vault-low) assumed away at payouts
  - Oracle rate nonzero, no venue reentry
  - vpAMM pools refuse donations
  - Venue values move only with own flows
  - Payout narrowed conf: only partly liquid, zero-reporting venues
  - Genuine hooks report their own keys (issue 278)
  - Canonical PoolManager: price band, zero fee, exact legs
- **Bounds**
  - Loops up to 3 iterations (one conf: 8)
  - Four gain-step slices: two iterations, venues, currencies
  - Slices cap currencies and venues at three
  - Rent-book narrowed conf: two iterations, real counterexamples
  - Tokens fee-free, non-rebasing, never blocking; five holders max
  - Balances within 128 bits, 18 decimals at most

#### Valid State

| Properties | Status |
|---|---|
| [MV-VS-01](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L6-L11) `reservationWithinFloat`<br>The reserved part of the float never exceeds the float the protocol holds. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-02](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L13-L26) `custodySlackNonNegative`<br>The protocol's USDC and watermarks cover its float, manager purse and the currency's USDC books. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_ledger.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> [Known issue #376](#issue-376) |
| [MV-VS-03](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L28-L40) `liveHeadroomNonNegative`<br>A live registered currency's fiat escrow covers its redemption token supply at the USDC scale. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-04](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L42-L52) `redemptionSupplyIsPositionPlusParked`<br>Every RT of a registered currency is in its vpAMM position or the protocol's parked book. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-05](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L54-L71) `parkedFiatHeld`<br>The core holds at least the fiat-tracking tokens its parked book records for a registered currency. | <a href="./confs/MetaVifi/MetaVifi_state_ledger/valid_state_ledger.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-06](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L73-L84) `redemptionHeldOnlyByCoreAndPool`<br>No account but the protocol and the PoolManager holds a registered currency's RT. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-07](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L86-L98) `poolRedemptionIsPosition`<br>The PoolManager holds exactly the redemption tokens of a registered currency's vpAMM position. | <a href="./confs/MetaVifi/MetaVifi_state_ledger/valid_state_ledger.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-08](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L100-L109) `terminatedHasLockedRate`<br>A terminated currency carries a nonzero locked claim rate. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_termination.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-09](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L111-L120) `lockedRateImpliesTerminated`<br>A currency carries a locked claim rate only once it is terminated. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_termination.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-10](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L122-L131) `terminatedHasNoParkedRedemption`<br>A terminated currency keeps no redemption tokens in the parked book. | <a href="./confs/MetaVifi/MetaVifi_state/valid_state_termination_contraction.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-11](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L133-L142) `terminatedHasNoHub`<br>A terminated currency keeps no USDC on the hub. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_termination.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-12](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L144-L153) `terminatedHasNoVaultFees`<br>A terminated currency owes the vault no fees. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_termination.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-13](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L155-L160) `listedCurrencyRegistered`<br>Every id in the currency registry names a registered currency. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-14](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L162-L170) `registeredCurrencyListed`<br>A registered currency is listed in the currency registry. | <a href="./confs/MetaVifi/MetaVifi_state/valid_state_registry.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-16](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L172-L177) `otcRetentionFloorWithinOne`<br>The OTC desk's fiat retention floor never exceeds the whole of its parked fiat book at genesis. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-17](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L179-L184) `otcRedemptionFloorWithinOne`<br>The OTC desk's redemption retention floor never exceeds its whole parked redemption book at genesis. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-18](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L186-L195) `registeredCurrencyHasThetaFloor`<br>A registered currency carries a nonzero theta floor. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-18a](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state_registry_theta_floor_run.spec#L8-L18) `registeredCurrencyHasThetaFloorWithFloorHeld`<br>A registered currency carries a nonzero theta floor, the deployment's positive floor held. | <a href="./confs/MetaVifi/MetaVifi_state/valid_state_registry_theta_floor.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VS-19](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L197-L202) `globalPauseCopiesAgree`<br>The global pause deadline and the copy every currency's theta clock reads agree. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_pause.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-20](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L204-L209) `globalPauseWithinLongestPause`<br>The global pause never runs past the longest pause the protocol admits, counted from now. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_pause.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-21](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L211-L216) `currencyPauseWithinLongestPause`<br>A currency's pause never runs past the longest pause the protocol admits, counted from now. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_pause.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-22](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L218-L223) `globalPauseAboveEnvFloor`<br>A set global pause deadline is no earlier than the earliest block time the proofs allow. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_pause.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-23](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L225-L230) `currencyPauseAboveEnvFloor`<br>A set currency pause deadline is no earlier than the earliest block time the proofs allow. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_pause.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-24](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L232-L237) `cosignNotAfterNow`<br>A currency's termination cosign is never stamped in the future. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_pause.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-25](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L239-L245) `cosignAboveEnvFloor`<br>A set termination cosign stamp is no earlier than the earliest block time the proofs allow. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_pause.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-26](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L247-L252) `defendWindowStartNotAfterNow`<br>A currency's defend window never starts in the future. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_pause.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-27](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L254-L259) `defendWindowStartAboveEnvFloor`<br>A set defend window start is no earlier than the earliest block time the proofs allow. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_pause.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-28](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L261-L270) `belowFloorImpliesOpenBreach`<br>A currency whose theta clock reads below its floor has an open breach record. | <a href="./confs/MetaVifi/MetaVifi_state_clocks/valid_state_theta.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-29](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L272-L281) `noBreachRecordHasNoStretchStart`<br>A theta clock with no open breach record has no stretch below the floor started. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_theta.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-30](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L283-L292) `noBreachRecordHasNoHeldStart`<br>A theta clock with no open breach record has no hold started. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_theta.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-31](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L294-L303) `noBreachRecordHasNoTimeBelow`<br>A theta clock with no open breach record has counted no time below the floor. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_theta.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-32](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L305-L315) `noBreachRecordHasNoPausedTime`<br>A theta clock with no open breach record has counted no paused time. | <a href="./confs/MetaVifi/MetaVifi_state_clocks/valid_state_theta.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-33](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L317-L327) `noBreachRecordHasNoPauseStart`<br>A theta clock with no open breach record has no pause started. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_theta.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-34](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L329-L338) `unsettledPauseStartIffBelowFloor`<br>A theta clock holds an unsettled pause start exactly while its currency reads below the floor. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_theta.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-35](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L340-L350) `breachStartNotAfterHeldStart`<br>A breach record never opens after a recorded hold start. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_theta.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-36](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L352-L360) `heldStartNotAfterStretchStart`<br>A hold never starts after the current stretch below the floor. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_theta.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-37](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L362-L370) `stretchStartNotAfterNow`<br>A stretch below the theta floor never starts in the future. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_theta.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-38](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L372-L380) `pauseStartNotBeforeStretchStart`<br>While a currency reads below its floor, its clock's pause start never precedes the stretch start. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_theta.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-39](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L382-L387) `pauseStartNotAfterNow`<br>A pause start on a currency's theta clock is never in the future. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_theta.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-40](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L389-L394) `breachRecordAboveEnvFloor`<br>An open breach record starts no earlier than the earliest block time the proofs allow. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_theta.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-41](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L396-L408) `pausedTimeWithinTimeBelow`<br>A theta clock's paused time never exceeds its time below the floor, the current stretch included. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_theta.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-41a](./specs/MetaVifi/MetaVifi_state_clocks/MetaVifi_valid_state_theta_clock_stretch_run.spec#L8-L22) `thetaClockPausedTimeWithinOpenStretch`<br>While below, a theta clock's paused time fits inside its open stretch; above, it is zero. | <a href="./confs/MetaVifi/MetaVifi_state_clocks/valid_state_theta_clock_stretch.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VS-42](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L410-L418) `listVenuesAreListed`<br>Every venue on the venue list is listed. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-43](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L420-L432) `listedVenueInList`<br>Every listed venue is on the venue list. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-44](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L434-L443) `venueListUnique`<br>The venue list never holds one venue twice. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-45](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L445-L450) `closedVenueStaysListed`<br>A closed venue stays listed. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-46](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L452-L460) `closedVenueHasNoCap`<br>A closed venue has no exposure cap. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-47](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L462-L467) `unlistedVenueHasNoCap`<br>An unlisted venue has no exposure cap. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-48](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L469-L474) `unlistedVenueHasNoGainCeiling`<br>An unlisted venue has no gain ceiling. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-49](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L476-L481) `unlistedVenueHasNoMaxAge`<br>An unlisted venue has no maximum report age. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-50](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L483-L488) `unlistedVenueHasNoFreezeWindow`<br>An unlisted venue has no freeze window. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-51](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L490-L495) `unlistedVenueNotSilent`<br>An unlisted venue carries no silence stamp. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-52](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L497-L506) `unlistedVenueHasNoWatermark`<br>An unlisted venue carries no watermark. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-53](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L508-L513) `listedVenueMaxAgeAtLeastOneDay`<br>A listed venue's maximum report age is at least one day. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-54](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L515-L520) `listedVenueMaxAgeAtMostThirtyDays`<br>A listed venue's maximum report age is at most thirty days. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-55](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L522-L527) `listedVenueGainCeilingAtMostWhole`<br>A listed venue's gain ceiling never exceeds the whole of its value. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-56](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L529-L535) `listedVenueFreezeWithinLongestPause`<br>A listed venue's freeze window never exceeds the longest pause the protocol admits. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-57](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L537-L542) `listedVenueRaiseStampAboveEnvFloor`<br>A listed venue's last cap raise is stamped no earlier than the earliest block time the proofs allow. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-58](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L544-L549) `venueRaiseStampNotAfterNow`<br>A venue's last cap raise is never stamped in the future. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-59](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L551-L556) `venueSilenceNotAfterNow`<br>A venue's silence stamp is never in the future. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-60](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L558-L563) `listedVenueImpliesExemptionSpent`<br>Once any venue is listed, the one time listing exemption is spent. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_venues.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-61](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L565-L570) `rampInitialCapPositive`<br>The exposure ramp's initial cap is positive. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-62](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L572-L577) `rampInitialCapWithinCompiledMaximum`<br>The exposure ramp's initial cap stays within the compiled maximum of 500 bps. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-63](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L579-L584) `rampStepPositive`<br>The exposure ramp's step is positive. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-64](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L586-L591) `rampStepWithinCompiledMaximum`<br>The exposure ramp's step stays within the compiled maximum of 500 bps. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-65](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L593-L598) `rampCeilingAtLeastInitialCap`<br>The exposure ramp's ceiling is at least its initial cap. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-66](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L600-L605) `rampCeilingWithinCompiledMaximum`<br>The exposure ramp's ceiling stays within the compiled maximum of 4000 bps. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-67](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L607-L612) `rampWindowAtLeastOneDay`<br>The exposure ramp's window lasts at least one day. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-68](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L614-L619) `deprecatedAdapterUnset`<br>The deprecated adapter pointer stays unset. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-72](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L621-L630) `unregisteredCurrencyNotPaused`<br>An unregistered currency id carries no pause deadline. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-73](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L632-L641) `unregisteredCurrencyNotCosigned`<br>An unregistered currency id carries no termination cosign. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-74](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L643-L652) `unregisteredCurrencyHasNoDefendSpend`<br>An unregistered currency id has spent no defend budget. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-75](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L654-L663) `unregisteredCurrencyHasNoDefendWindow`<br>An unregistered currency id has no defend window started. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-76](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L665-L674) `unregisteredCurrencyHasNoOtcLimit`<br>An unregistered currency id carries no OTC premium limit. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-77](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L676-L685) `unregisteredCurrencyHasNoRetentionFloor`<br>An unregistered currency id carries no OTC fiat retention floor. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-78](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L687-L696) `unregisteredCurrencyHasNoRedemptionFloor`<br>An unregistered currency id carries no OTC redemption retention floor. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-79](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L698-L707) `unregisteredCurrencyHasNoRentIndex`<br>An unregistered currency id carries no rent index. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-80](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L709-L718) `unregisteredCurrencyHasNoBreachRecord`<br>An unregistered currency id carries no theta breach record. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-81](./specs/MetaVifi/MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec#L6-L11) `reservationWithinFloatAcrossCurrencies`<br>With two currencies registered, the float's reserved part never exceeds the protocol's float. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-82](./specs/MetaVifi/MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec#L13-L20) `custodySlackNonNegativeAcrossCurrencies`<br>The protocol's USDC and watermarks cover its float, manager purse and both currencies' USDC books. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/MetaVifi/MetaVifi_currency_pair/currency_pair_valid_state_ledger.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> [Known issue #376](#issue-376) |
| [MV-VS-83](./specs/MetaVifi/MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec#L22-L28) `liveHeadroomNonNegativeForEachCurrency`<br>Each live registered currency's fiat escrow covers its redemption token supply at the USDC scale. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-84](./specs/MetaVifi/MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec#L30-L36) `redemptionSupplyIsPositionPlusParkedForEachCurrency`<br>Each registered currency's RT sits in its vpAMM position or in the protocol's parked book. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-85](./specs/MetaVifi/MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec#L38-L57) `parkedFiatHeldForEachCurrency`<br>The protocol holds at least the FT its parked book records for each registered currency. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-86](./specs/MetaVifi/MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec#L59-L69) `redemptionHeldOnlyByCoreAndPoolForEachCurrency`<br>No account but the protocol and the PoolManager holds any registered currency's RT. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-87](./specs/MetaVifi/MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec#L71-L82) `poolRedemptionIsPositionForEachCurrency`<br>The PoolManager holds exactly each registered currency's redemption tokens of its vpAMM position. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-88](./specs/MetaVifi/MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec#L84-L89) `terminatedHasLockedRateForEachCurrency`<br>Each terminated currency carries a nonzero locked claim rate. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-89](./specs/MetaVifi/MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec#L91-L96) `lockedRateImpliesTerminatedForEachCurrency`<br>A currency carries a locked claim rate only once it is terminated, whichever of the two it is. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-90](./specs/MetaVifi/MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec#L98-L103) `terminatedHasNoParkedRedemptionForEachCurrency`<br>Each terminated currency keeps no redemption tokens in the parked book. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-91](./specs/MetaVifi/MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec#L105-L110) `terminatedHasNoHubForEachCurrency`<br>Each terminated currency keeps no USDC on the hub. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-92](./specs/MetaVifi/MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec#L112-L117) `terminatedHasNoVaultFeesForEachCurrency`<br>Each terminated currency owes the vault no fees. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-93](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec#L6-L14) `listedCurrencyRegisteredForAnyId`<br>Every id the currency registry lists names a registered currency, the second registration included. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VS-94](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec#L16-L27) `registeredCurrencyListedForAnyId`<br>Every registered currency is listed in the currency registry, the second registration included. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VS-95](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec#L29-L39) `registeredCurrencyHasThetaFloorForAnyId`<br>Every registered currency carries a nonzero theta floor, the second registration included. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VS-96](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec#L41-L50) `unregisteredCurrencyNotPausedForAnyId`<br>A nonzero currency id still to be registered carries no pause deadline. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VS-97](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec#L52-L61) `unregisteredCurrencyNotCosignedForAnyId`<br>A nonzero currency id still to be registered carries no termination cosign. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VS-98](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec#L63-L72) `unregisteredCurrencyHasNoDefendSpendForAnyId`<br>A nonzero currency id still to be registered has spent no defend budget. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VS-99](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec#L74-L83) `unregisteredCurrencyHasNoDefendWindowForAnyId`<br>A nonzero currency id still to be registered has no defend window started. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VS-100](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec#L85-L95) `unregisteredCurrencyHasNoOtcLimitForAnyId`<br>A nonzero currency id still to be registered carries no OTC premium limit. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VS-101](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec#L97-L106) `unregisteredCurrencyHasNoRetentionFloorForAnyId`<br>A nonzero currency id still to be registered carries no OTC fiat retention floor. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VS-102](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec#L108-L117) `unregisteredCurrencyHasNoRedemptionFloorForAnyId`<br>A nonzero currency id still to be registered carries no OTC redemption retention floor. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VS-103](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec#L119-L128) `unregisteredCurrencyHasNoRentIndexForAnyId`<br>A nonzero currency id still to be registered carries no rent index. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VS-104](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec#L130-L139) `unregisteredCurrencyHasNoBreachRecordForAnyId`<br>A nonzero currency id still to be registered carries no theta breach record. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VS-105](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec#L141-L149) `currencyIdsUniqueForAnyId`<br>The currency registry never lists one id twice, the second registration included. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VS-106](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L720-L724) `thetaFloorIsPositive`<br>The theta floor every registration is checked against is positive. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_registry.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-107](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec#L151-L154) `thetaFloorIsPositiveForAnyId`<br>The theta floor every registration is checked against is positive, on the genesis lane. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VS-108](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L726-L730) `rrMaxAtLeastPar`<br>The reserve ratio cap of convertExcessHeadroom is at or above par. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VS-110](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L732-L736) `pauseMaxWithinOneWeek`<br>The longest pause the protocol admits is positive and at most seven days. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_registry.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-111](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L738-L742) `defendWindowAtLeastOneDay`<br>The defend window lasts at least one day. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_registry.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-112](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L744-L748) `defendCapWithinCompiledMaximum`<br>The defend cap is positive and stays within the compiled maximum of 2500 bps. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_registry.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-113](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L750-L755) `retiredClockRecordsStayEmpty`<br>The three retired per-currency clock records stay empty. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_retired.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-114](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L757-L774) `breachTimeWithinTheRecordsAge`<br>A breach record never counts more time below than has passed since it opened. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_valid_state_theta.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VS-115](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec#L156-L163) `thetaFloorOnlyOnRegisteredForAnyId`<br>A currency id carries a theta floor only once it is registered, the second registration included. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VS-116](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec#L165-L176) `registeredThetaFloorAtLeastTheCoreBoundForAnyId`<br>Every registered currency's theta floor is at least the protocol's lowest admitted floor. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VS-119](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_answers.spec#L20-L38) `mvTheClockKeepsTheTimesItsBreachTimeSubtractsInOrder`<br>A theta clock keeps the times its breach time subtracts in order, its settled pause in its stretch. | <a href="./confs/MetaVifi/MetaVifi_termination_theta/theta_clock_slice_answers.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VS-120](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_answers.spec#L10-L18) `mvAnOpenRecordKeepsAStretchStart`<br>A clock below its floor has an open record, and an open record's stretch start is never zero. | <a href="./confs/MetaVifi/MetaVifi_termination_theta/theta_clock_slice_answers.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VS-121](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_fixed_dip.spec#L10-L17) `mvTheSavedTotalStaysWithinTheGraceWindow`<br>The fixed clock's saved total stays within the grace window the core passes to every step. | <a href="./confs/MetaVifi/MetaVifi_termination_theta/theta_clock_slice_fixed_dip.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VS-122](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state_ft_supply.spec#L17-L40) `fiatSupplyCoversPoolAndParked`<br>A registered currency's fiat token supply covers the PoolManager's fiat tokens and the parked fiat. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |

#### Variable Transitions

| Properties | Status |
|---|---|
| [MV-VT-01](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec#L5-L20) `vtMvTerminatedEscrowFallsOnlyByAFiatClaim`<br>Apart from swaps, a terminated currency's fiat escrow never rises, and falls only by a fiat claim. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VT-02](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec#L22-L34) `vtMvTerminatedRentBookNeverRises`<br>Apart from swaps, no call raises a terminated currency's rent book. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VT-03](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec#L36-L54) `vtMvTerminatedCurrencyIssuesNoTokens`<br>Apart from swaps, a terminated currency's RT supply and position hold and its FT supply only falls. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VT-04](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec#L56-L70) `vtMvReservationMovesOnlyThroughItsVaultCalls`<br>Apart from swaps, the reservation moves only through reserveFloat, releaseFloat and drawFloat. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VT-05](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec#L72-L83) `vtMvRentBookFallsOnlyByARentClaim`<br>Apart from swaps, a currency's rent book falls only through a rent claim. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VT-06](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec#L85-L99) `vtMvFloatRisesOnlyByADepositOrAHubPull`<br>Apart from swaps and termination, the float grows only by a vault deposit or a pull from a hub. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VT-07](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec#L101-L114) `vtMvManagerPurseMovesOnlyThroughItsFees`<br>Apart from swaps, the manager's purse moves only through accrueManagerFee and collectManagerFee. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VT-08](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec#L116-L131) `vtMvLiveFeeBookFallsOnlyByTheMarkOrTermination`<br>Apart from swaps, only marks, realized losses or termination lower a live currency's vault fee book. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VT-09](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec#L133-L191) `vtMvRegisteredCurrencyKeepsItsTerms`<br>Apart from swaps, a registered currency keeps its tokens, keys, fee terms and issuer, and its theta floor outside setThetaMin. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VT-10](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec#L193-L207) `vtMvWiringIsSetOnce`<br>Outside currency registration, no external function changes a set vault, factory or keeper address. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VT-11](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec#L209-L219) `vtMvCosignIsNeverCleared`<br>Apart from swaps, a termination cosign, once given, is never cleared. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VT-12](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec#L221-L236) `vtMvRampNeverMoves`<br>Apart from swaps, no call moves the exposure ramp fixed at construction. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VT-13](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_variable_transitions.spec#L5-L64) `vtMvRegisteredCurrencyKeepsItsTermsForAnyId`<br>No call, a second registration included, changes a registered currency's terms; its theta floor moves only through setThetaMin. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_variable_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VT-14](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_variable_transitions.spec#L66-L79) `vtMvRegistryListOnlyGrows`<br>The currency registry never shortens and never rewrites an id it lists. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_variable_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VT-15](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec#L238-L255) `vtMvTerminatedEscrowFallsAtMostByTheBurnedValue`<br>Apart from swaps, a terminated currency's escrow falls at most by the burned FT at its claim rate. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VT-16](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_legs_run.spec#L26-L40) `vtMvLegsMintToAndBurnFromTheCoreOnly`<br>Apart from swaps, FT and RT are minted only to the protocol, burned only from it or a fiat claimant. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_legs.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VT-17](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_legs_run.spec#L42-L54) `vtMvFeeBooksRiseOnlyInASwap`<br>Apart from swaps, neither fee book of a currency rises, the vault's fee book nor the rent book. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_fee_books.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VT-18](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec#L257-L272) `vtMvTerminatedParkedFiatRisesOnlyBySweep`<br>Apart from swaps, an already terminated currency's parked fiat only rises, by a stable pool sweep. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_parked_fiat.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VT-19](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_fiat_claim.spec#L8-L27) `vtMvAFiatClaimPaysTheFlooredQuotientAndBurnsItsAmount`<br>A fiat claim pays the floored quotient from the escrow and burns exactly the fiat it names. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_fiat_claim.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VT-21](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_outflows.spec#L8-L30) `vtMvCoreUsdcLeavesOnlyThroughItsPayouts`<br>★ USDC leaves the core only by a float draw, contraction, claim, fee, deposit or USDC-fiat liquidity add. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_usdc_payouts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VT-25a](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_fiat_claim_books.spec#L8-L22) `vtMvAFiatClaimMovesOnlyItsEscrowByWhatItPaysOnTheSingleScene`<br>A fiat claim lowers its currency's escrow by exactly what it pays and moves no other book of it. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_fiat_claim_books.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VT-26a](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_rent_claim_books.spec#L8-L22) `vtMvARentClaimMovesOnlyItsRentBookByWhatItPaysOnTheSingleScene`<br>A rent claim lowers its currency's rent book by exactly what it pays and moves no other book of it. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_rent_claim_books.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VT-27](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_hook_calls.spec#L9-L22) `vtMvNoDoorCallsAHookMutatorButTheRegisteredSsammHook`<br>No external function calls a hook mutator on any address but the currency's registered ssAMM hook. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_hook_calls.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VT-28](./specs/MetaVifi/MetaVifi_swaps/MetaVifi_exit_out_slice_redemption_burns.spec#L17-L34) `vtMvAContractionBurnsRedemptionTokensOnlyWithFiat`<br>A contraction burns no redemption token without fiat but in an exercise whose fiat rounds to zero. | <a href="./confs/MetaVifi/MetaVifi_swaps/exit_out_slice_redemption_burns.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VT-29](./specs/MetaVifi/MetaVifi_swaps/MetaVifi_exit_out_slice_excess.spec#L33-L51) `vtMvAContractionNeverRaisesTheConvertibleExcess`<br>A contraction never raises a currency's convertible excess beyond the exit's rounding. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/MetaVifi/MetaVifi_swaps/exit_out_slice_excess.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> [Issue #31](#issue-audit-31) |
| [MV-VT-30](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_hub_push_defend.spec#L14-L23) `vtMvAHubPushNeverRaisesTheAllocatorsDefendAllowance`<br>A hub push never raises the Allocator's remaining defend allowance in its window. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_hub_push_defend.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> [Issue #15](#issue-audit-15) |
| [MV-VT-30a](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_hub_push_defend_admitted_no_redemption_supply_run.spec#L18-L30) `vtMvAHubPushNeverRaisesTheAllocatorsDefendAllowanceWithNoRedemptionSupply`<br>With no redemption supply, a hub push never raises the Allocator's remaining defend allowance. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_hub_push_defend_admitted_no_redemption_supply.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Issue #15](#issue-audit-15), acknowledged |
| [MV-VT-30b](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_hub_push_defend_admitted_positive_redemption_supply_run.spec#L18-L30) `vtMvAHubPushNeverRaisesTheAllocatorsDefendAllowanceWithARedemptionSupply`<br>With a redemption supply, a hub push never raises the Allocator's remaining defend allowance. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_hub_push_defend_admitted_positive_redemption_supply.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VT-31](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_post_close_sweep.spec#L8-L23) `vtMvAPostCloseSweepLowersTheEscrowOfTheFtItParks`<br>A sweep after the close that parks FT worth a raw USDC unit lowers the escrow held for fiat claims. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VT-47](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_oracle_reads.spec#L13-L24) `vtMvANonPricingDoorNeverAsksTheOracle`<br>No external function but expansion and contraction asks the oracle whether its rate is stale. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-VT-52](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_wiring_frame.spec#L8-L21) `vtMvARegistrationNeverMovesTheWiring`<br>A currency registration never moves the vault, factory or keeper address. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_wiring_frame.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VT-56](./specs/MetaVifi/MetaVifi_usdc_doors/MetaVifi_usdc_doors_swaps.spec#L26-L36) `vtMvAnExpansionNeverLowersTheCoresUsdc`<br>An expansion never lowers the core's USDC balance. | <a href="./confs/MetaVifi/MetaVifi_usdc_doors/usdc_doors_expansion.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VT-57](./specs/MetaVifi/MetaVifi_usdc_doors/MetaVifi_usdc_doors_swaps.spec#L38-L52) `vtMvAContractionLowersTheCoresUsdcByAtMostItsPayout`<br>A contraction lowers the core's USDC balance by at most the payout it returns. | <a href="./confs/MetaVifi/MetaVifi_usdc_doors/usdc_doors_contraction.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VT-58](./specs/MetaVifi/MetaVifi_usdc_doors/MetaVifi_usdc_doors_mark.spec#L32-L43) `vtMvAMarkOrALossRealizationNeverLowersTheCoresUsdc`<br>A yield mark or a loss realization never lowers the core's USDC balance. | <a href="./confs/MetaVifi/MetaVifi_usdc_doors/usdc_doors_mark.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VT-59](./specs/MetaVifi/MetaVifi_usdc_doors/MetaVifi_usdc_doors_mark.spec#L45-L55) `vtMvAnEnforcedTerminationNeverLowersTheCoresUsdc`<br>An enforced termination never lowers the core's USDC balance. | <a href="./confs/MetaVifi/MetaVifi_usdc_doors/usdc_doors_enforce_termination.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VT-60](./specs/MetaVifi/MetaVifi_usdc_doors/MetaVifi_usdc_doors_registration.spec#L26-L36) `vtMvARegistrationNeverLowersTheCoresUsdc`<br>A currency registration never lowers the core's USDC balance. | <a href="./confs/MetaVifi/MetaVifi_usdc_doors/usdc_doors_registration.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VT-61](./specs/MetaVifi/MetaVifi_usdc_doors/MetaVifi_usdc_doors_swaps.spec#L54-L69) `vtMvASwapNeverLowersAFeeBook`<br>An expansion or a contraction never lowers a fee book, the vault's or the rent book. | <a href="./confs/MetaVifi/MetaVifi_usdc_doors/usdc_doors_fee_books_swaps.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VT-62](./specs/MetaVifi/MetaVifi_usdc_doors/MetaVifi_usdc_doors_registration.spec#L38-L52) `vtMvARegistrationLeavesTheRegisteredCurrencysFeeBooks`<br>A registration leaves an already registered currency's vault fee book and rent book unmoved. | <a href="./confs/MetaVifi/MetaVifi_usdc_doors/usdc_doors_fee_books_registration.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VT-63](./specs/MetaVifi/MetaVifi_usdc_doors/MetaVifi_usdc_doors_mark.spec#L57-L69) `vtMvAMarkOrALossRealizationNeverRaisesAFeeBook`<br>A yield mark or a loss realization never raises a fee book, the vault's or the rent book. | <a href="./confs/MetaVifi/MetaVifi_usdc_doors/usdc_doors_fee_books_mark.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VT-64](./specs/MetaVifi/MetaVifi_usdc_doors/MetaVifi_usdc_doors_mark.spec#L71-L86) `vtMvATerminationNeverRaisesAFeeBook`<br>A declared or an enforced termination never raises a fee book, the vault's or the rent book. | <a href="./confs/MetaVifi/MetaVifi_usdc_doors/usdc_doors_fee_books_termination.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VT-65](./specs/MetaVifi/MetaVifi_usdc_doors/MetaVifi_usdc_doors_mark.spec#L88-L95) `vtMvADeclaredTerminationEmptiesTheVaultsFeeBook`<br>A declared termination empties the currency's vault fee book. | <a href="./confs/MetaVifi/MetaVifi_usdc_doors/usdc_doors_fee_books_declared_close.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VT-66](./specs/MetaVifi/MetaVifi_usdc_doors/MetaVifi_usdc_doors_swaps.spec#L71-L84) `vtMvASwapMintsAndBurnsTheLegsAtTheCoreOnly`<br>An expansion or a contraction mints FT and RT only to the core and burns them only from the core. | <a href="./confs/MetaVifi/MetaVifi_usdc_doors/usdc_doors_legs_swaps.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VT-67](./specs/MetaVifi/MetaVifi_usdc_doors/MetaVifi_usdc_doors_registration.spec#L54-L65) `vtMvARegistrationMintsTheLegsToTheCoreOnly`<br>A registration mints FT and RT only to the core and burns none from another holder. | <a href="./confs/MetaVifi/MetaVifi_usdc_doors/usdc_doors_legs_registration.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VT-68](./specs/MetaVifi/MetaVifi_usdc_doors/MetaVifi_usdc_doors_mark.spec#L97-L107) `vtMvAMarkOrALossRealizationMintsAndBurnsTheLegsAtTheCoreOnly`<br>A yield mark or a loss realization mints FT and RT only to the core and burns them only from it. | <a href="./confs/MetaVifi/MetaVifi_usdc_doors/usdc_doors_legs_mark.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VT-69](./specs/MetaVifi/MetaVifi_usdc_doors/MetaVifi_usdc_doors_mark.spec#L109-L122) `vtMvATerminationMintsAndBurnsTheLegsAtTheCoreOnly`<br>A declared or an enforced termination mints FT and RT only to the core and burns them only from it. | <a href="./confs/MetaVifi/MetaVifi_usdc_doors/usdc_doors_legs_termination.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-VT-70](./specs/MetaVifi/MetaVifi_usdc_doors/MetaVifi_usdc_doors_swaps.spec#L86-L95) `vtMvAnExpansionNeverRaisesTheFloat`<br>An expansion never raises the float. | <a href="./confs/MetaVifi/MetaVifi_usdc_doors/usdc_doors_float_expansion.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VT-71](./specs/MetaVifi/MetaVifi_usdc_doors/MetaVifi_usdc_doors_swaps.spec#L97-L106) `vtMvAContractionNeverRaisesTheFloat`<br>A contraction never raises the float. | <a href="./confs/MetaVifi/MetaVifi_usdc_doors/usdc_doors_float_contraction.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VT-72](./specs/MetaVifi/MetaVifi_usdc_doors/MetaVifi_usdc_doors_mark.spec#L124-L135) `vtMvALossRealizationRaisesTheFloatOnlyByAClose`<br>A loss realization raises the float only when it closes a currency. | <a href="./confs/MetaVifi/MetaVifi_usdc_doors/usdc_doors_float_loss.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VT-73](./specs/MetaVifi/MetaVifi_usdc_doors/MetaVifi_usdc_doors_hook_calls.spec#L15-L32) `vtMvAMarkALossOrATerminationCallsAHookMutatorOnlyOnTheRegisteredSsammHook`<br>A mark, a loss realization or a termination calls a hook mutator only on the registered ssAMM hook. | <a href="./confs/MetaVifi/MetaVifi_usdc_doors/usdc_doors_hook_calls.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-VT-74](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_oracle_reads_mint.spec#L15-L27) `vtMvADeskOffExpansionNeverAsksTheOracle`<br>An expansion with the desk off never asks the oracle whether its rate is stale. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_oracle_reads_mint.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-VT-75](./specs/MetaVifi/MetaVifi_currency_pair/MetaVifi_currency_pair_pull_from_hub.spec#L5-L19) `vtMvAPullDebitsOnlyItsOwnCurrencysHub`<br>A pull lowers its own currency's hub by the amount and leaves another currency's hub as it was. | <a href="./confs/MetaVifi/MetaVifi_currency_pair/currency_pair_pull_from_hub.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |

#### State Transitions

| Properties | Status |
|---|---|
| [MV-ST-01](./specs/MetaVifi/MetaVifi_state/MetaVifi_state_transitions.spec#L5-L18) `stMvTerminationIsFinal`<br>A terminated currency stays terminated, at the claim rate it locked. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_state_transitions.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-ST-02](./specs/MetaVifi/MetaVifi_state/MetaVifi_state_transitions.spec#L20-L30) `stMvListingExemptionStaysSpent`<br>Once spent, the one-time listing exemption is never restored. | <a href="./confs/MetaVifi/MetaVifi_state/state_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### High Level

| Properties | Status |
|---|---|
| [MV-HL-01](./specs/MetaVifi/MetaVifi_math/MetaVifi_math_slice_high_level.spec#L6-L12) `hlMvMintRedemptionLegCappedByHeadroom`<br>A mint issues at most one RT per dollar, plus the headroom only when lambda is above one. | <a href="./confs/MetaVifi/MetaVifi_math/math_slice_high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-02](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level.spec#L8-L25) `hlMvExpansionAtOrBelowOracleRateNeverLowersHeadroom`<br>An expansion never lowers headroom at a books' rate up to the oracle's, save lambda rounding to one. | <a href="./confs/MetaVifi/MetaVifi_high_level_expansion/high_level_expansion_over_steps.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-HL-02a](./specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_expansion_steps.spec#L8-L17) `hlMvTheFundingRateAtOrBelowOracleRateIsAtMostOne`<br>With the books' rate at or below the oracle's, the funding rate quoted at it never exceeds one. | <a href="./confs/MetaVifi/MetaVifi_high_level_expansion/high_level_expansion_steps.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-02b](./specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_expansion_steps.spec#L19-L27) `hlMvTheFundedRedemptionAtMostOneFundsNoSubsidy`<br>At a funding rate of one or less, an expansion's funded RT never exceeds the dollars paid in. | <a href="./confs/MetaVifi/MetaVifi_high_level_expansion/high_level_expansion_steps.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-03](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level.spec#L27-L42) `hlMvContractionNeverLowersProtocolRate`<br>A contraction never lowers pR, the FT supply over the RT supply. | <a href="./confs/MetaVifi/MetaVifi_high_level/high_level.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-HL-03c](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_exit_rate_steps.spec#L8-L23) `hlMvTheExactInExitBookStepNeverLowersProtocolRate`<br>An exact-in exit's exercise burn, at the rate the exit reads, never lowers the books' rate. | <a href="./confs/MetaVifi/MetaVifi_high_level/high_level_exit_rate_steps.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-03d](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_exit_rate_steps.spec#L25-L40) `hlMvTheExactOutExitBookStepNeverLowersProtocolRate`<br>An exact-out exit's exercise burn, at the rate the exit reads, never lowers the books' rate. | <a href="./confs/MetaVifi/MetaVifi_high_level/high_level_exit_rate_steps.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-04](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_contraction_headroom.spec#L5-L16) `hlMvContractionNeverLowersHeadroom`<br>A contraction never lowers headroom. | <a href="./confs/MetaVifi/MetaVifi_high_level/high_level_contraction_headroom.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-HL-04c](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_contraction_headroom.spec#L18-L32) `hlMvContractionWithTheDeskOffNeverLowersHeadroom`<br>With the OTC desk off, a contraction never lowers headroom. | <a href="./confs/MetaVifi/MetaVifi_high_level/high_level_contraction_headroom_desk_off.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-HL-04d](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_contraction_headroom.spec#L34-L48) `hlMvContractionWithTheDeskOnNeverLowersHeadroom`<br>With the OTC desk on, a contraction never lowers headroom. | <a href="./confs/MetaVifi/MetaVifi_high_level/high_level_contraction_headroom_desk_on.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-HL-05a](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_gain_step_books.spec#L7-L24) `hlMvTheGainStepMovesWatermarksByExactlyWhatItBooks`<br>In one venue's gain step, the books' total and the watermarks' total change by exactly as much. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_gain_step_books.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-HL-05d](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_high_level.spec#L9-L28) `hlMvTheMarkMovesTheBooksByTheWatermarksThePendingCreditAndWriteOffs`<br>A mark moves the books by the watermarks' change and pending credit, plus empty venues' write-offs. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_high_level.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-HL-05e](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_loss_writeoff.spec#L7-L27) `hlMvTheLossStepMovesTheBooksByTheWatermarksPlusAnEmptiedVenuesWriteOff`<br>A loss step moves the books by the watermarks' change plus an emptied venue's write-off. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_loss_writeoff.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-05f](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_pending_step.spec#L7-L18) `hlMvThePendingCreditBooksWhatItTakesOffThePendingGain`<br>The pending credit books exactly what it takes off the pending gain and moves no watermark. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_pending_step.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-06](./specs/MetaVifi/MetaVifi_termination/MetaVifi_mark_termination_declaration.spec#L10-L26) `hlMvDeclaredTerminationTakesExactlyTheBooksTheHoldersDoNotKeep`<br>A declared termination returns as the vault's take exactly its hub, fee share and released escrow. | <a href="./confs/MetaVifi/MetaVifi_termination/mark_termination_declaration.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-HL-07](./specs/MetaVifi/MetaVifi_termination/MetaVifi_mark_termination_declaration.spec#L28-L43) `hlMvDeclaredTerminationEmptiesHubAndFeeShareAndKeepsTheRentBook`<br>A declared termination leaves no hub and no vault fee share and keeps the Guarantors' rent book. | <a href="./confs/MetaVifi/MetaVifi_termination/mark_termination_declaration.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-HL-08](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level.spec#L44-L53) `hlMvDeployableFloatStaysWithinTheUnreservedFloat`<br>With its libraries running as written, deployable float never exceeds unreserved float. | <a href="./confs/MetaVifi/MetaVifi_high_level_float/high_level_float_views.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-HL-09](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level.spec#L55-L62) `hlMvDrawCeilingStaysWithinTheFloat`<br>With its libraries running as written, the draw ceiling never exceeds the float. | <a href="./confs/MetaVifi/MetaVifi_high_level_float/high_level_float_views.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-10](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level.spec#L64-L74) `hlMvLossOfTheWholeFloatZeroesTheDrawCeiling`<br>With its libraries running as written, a loss of the whole float zeroes the draw ceiling. | <a href="./confs/MetaVifi/MetaVifi_high_level_float/high_level_float_views.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-11](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_float_debit.spec#L10-L23) `hlMvRegistrationTakesTheDrawAndBufferLessTheIssuersStakeFromTheFloat`<br>A registration takes from the float exactly its mint draw and buffer, less the Issuer's stake. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_float_debit.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-12](./specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_expansion_fee.spec#L11-L31) `hlMvExpansionWithTheDeskOffBooksItsFeeRoundedUp`<br>An expansion with the OTC desk off raises the two fee books by its fee on the input, rounded up. | <a href="./confs/MetaVifi/MetaVifi_high_level_expansion/high_level_expansion_fee.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-HL-12a](./specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_expansion_fee_by_sign.spec#L5-L23) `hlMvAnExactOutExpansionWithTheDeskOffBooksItsFeeRoundedUp`<br>An exact-out expansion with the OTC desk off raises the two fee books by its fee on the input, rounded up. | <a href="./confs/MetaVifi/MetaVifi_high_level_expansion/high_level_expansion_fee_exact_out.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-HL-12b](./specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_expansion_fee_by_sign.spec#L25-L43) `hlMvAnExactInExpansionWithTheDeskOffBooksItsFeeRoundedUp`<br>An exact-in expansion with the OTC desk off raises the two fee books by its fee on the input, rounded up. | <a href="./confs/MetaVifi/MetaVifi_high_level_expansion/high_level_expansion_fee_exact_in.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-HL-13](./specs/MetaVifi/MetaVifi_termination/MetaVifi_mark_termination_close_claim.spec#L14-L27) `hlMvDeclaredTerminationKeepsAtMostTheHoldersClaimInTheEscrow`<br>A declared termination leaves the escrow at most the holders' claim at the locked rate, rounded up. | <a href="./confs/MetaVifi/MetaVifi_termination/mark_termination_close_claim.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-HL-16](./specs/MetaVifi/MetaVifi_math_exit/MetaVifi_exitmath_point_lemma.spec#L7-L11) `exitMathOptimalRAtTheSingleContractionPointIsTheCodesSize`<br>At the contraction point, ExitMath sizes one FT's exit at 716614711610956 redemption tokens. | <a href="./confs/MetaVifi/MetaVifi_math_exit/exitmath_point_lemma.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-16a](./specs/MetaVifi/MetaVifi_math_exit/MetaVifi_exitmath_capacity_point_lemma.spec#L7-L12) `exitMathSizesTheGenesisPointExitAtRest`<br>At the genesis point, ExitMath sizes its circulating fiat's exit at 9884033678782713277022 RT wei. | <a href="./confs/MetaVifi/MetaVifi_math_exit/exitmath_capacity_point_lemma.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-16b](./specs/MetaVifi/MetaVifi_math_exit/MetaVifi_exitmath_capacity_point_lemma.spec#L14-L19) `exitMathSizesTheGenesisPointExitOneRtSold`<br>With one RT sold at the genesis point, ExitMath sizes that exit at 9884105752808818646872 RT wei. | <a href="./confs/MetaVifi/MetaVifi_math_exit/exitmath_capacity_point_lemma.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-17](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level.spec#L76-L93) `hlMvConvertMovesExactlyTheExcess`<br>An excess headroom conversion moves exactly the escrow over its cap to the hub, RT supply unchanged. | <a href="./confs/MetaVifi/MetaVifi_high_level/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-18c](./specs/MetaVifi/MetaVifi_math_funded_rate/MetaVifi_math_slice_funded_r_restated.spec#L6-L20) `hlMvTheFixedFundedRIssuesWhatTheRestatedSummaryReturns`<br>The fixed fundedR issues exactly what the restated summary returns, and never reverts in bounds. | <a href="./confs/MetaVifi/MetaVifi_math_funded_rate/math_slice_funded_r_restated.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-22](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_exit_book_step_dollar.spec#L8-L33) `hlMvTheExactInExitBookStepTakesOneDollarPerRedemptionToken`<br>An exact-in exit's book step takes one dollar of escrow per redemption token and books its fee. | <a href="./confs/MetaVifi/MetaVifi_high_level/high_level_exit_book_step_dollar.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-23](./specs/MetaVifi/MetaVifi_math/MetaVifi_math_slice_genesis.spec#L5-L19) `hlMvGenesisMintsTheFiatLegAtTheReferenceRate`<br>Construct mints the FT at the reference rate it is handed, within the floor's rounding. | <a href="./confs/MetaVifi/MetaVifi_math/math_slice_genesis_fiat_leg.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-24](./specs/MetaVifi/MetaVifi_math/MetaVifi_math_slice_genesis.spec#L21-L36) `hlMvGenesisGivesTheIssuerATenthOfTheProvision`<br>Construct's Issuer fiat is a tenth of the provision at the rate plus the premium, within its floors. | <a href="./confs/MetaVifi/MetaVifi_math/math_slice_genesis_issuer.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-25](./specs/MetaVifi/MetaVifi_math/MetaVifi_math_slice_genesis.spec#L68-L82) `hlMvGenesisOpensThePoolAtThePremium`<br>Construct opens the vpAMM at the premium: its FT seed is its RT seed at the premium. | <a href="./confs/MetaVifi/MetaVifi_math/math_slice_genesis_pool_price.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-26](./specs/MetaVifi/MetaVifi_high_level_float/MetaVifi_high_level_hub_and_venue.spec#L39-L53) `hlMvAVenueDepositRaisesItsWatermarkByAtMostItsAmount`<br>A venue deposit raises its watermark by at most its amount, the float booking the rest as friction. | <a href="./confs/MetaVifi/MetaVifi_high_level_depth/high_level_deploy_idle.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-HL-30](./specs/MetaVifi/MetaVifi_high_level_float/MetaVifi_high_level_float_draw.spec#L8-L19) `hlMvADrawPastTheFloatTheLossLeavesIsRefused`<br>DrawFloat refuses a draw above the float the unbooked loss leaves. | <a href="./confs/MetaVifi/MetaVifi_high_level_float/high_level_float_draw.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-HL-30a](./specs/MetaVifi/MetaVifi_high_level_float/MetaVifi_high_level_float_draw_dust.spec#L8-L21) `hlMvADrawPastTheFloatALossAboveTheDustLeavesIsRefused`<br>DrawFloat refuses a draw above the float the unbooked loss leaves, once that loss tops the dust. | <a href="./confs/MetaVifi/MetaVifi_high_level_float/high_level_float_draw_dust_free_delivery.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-HL-31](./specs/MetaVifi/MetaVifi_high_level_float/MetaVifi_high_level_float_fee.spec#L8-L20) `hlMvAManagerFeeBooksWithinTheUnreservedFloat`<br>A manager fee books no more than the float the unbooked loss and the reservation leave. | <a href="./confs/MetaVifi/MetaVifi_high_level_float/high_level_float_fee.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-32](./specs/MetaVifi/MetaVifi_high_level_float/MetaVifi_high_level_float_reservation.spec#L8-L20) `hlMvAReservationTakesWithinTheUnreservedFloat`<br>A reservation takes no more than the float the unbooked loss and earlier reservations leave. | <a href="./confs/MetaVifi/MetaVifi_high_level_float/high_level_float_reservation.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-33](./specs/MetaVifi/MetaVifi_high_level_float/MetaVifi_high_level_float_hub_push.spec#L8-L22) `hlMvAHubPushMovesWithinTheDeployableFloat`<br>A push to a hub moves no more than the deployable float, which the unbooked loss lowers. | <a href="./confs/MetaVifi/MetaVifi_high_level_float/high_level_float_hub_push.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-36](./specs/MetaVifi/MetaVifi_high_level_vault/MetaVifi_high_level_vault_doors_keep_books.spec#L17-L37) `hlMvVaultCallsMoveNoCurrencyBook`<br>A vault call into the core moves none of a currency's books nor the Guarantors' rent index. | <a href="./confs/MetaVifi/MetaVifi_high_level_vault/high_level_vault_doors_keep_books.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-HL-37](./specs/MetaVifi/MetaVifi_high_level_vault/MetaVifi_high_level_parked_redemption_doors.spec#L16-L26) `hlMvParkedRedemptionFallsOnlyAtSwapsDepthMovesRealizationAndTermination`<br>Only swaps, depth moves, loss realization and termination lower the parked redemption tokens. | <a href="./confs/MetaVifi/MetaVifi_high_level_vault/high_level_parked_redemption_doors.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-39](./specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_expansion_steps_rate_at_or_above.spec#L8-L19) `hlMvTheFundingRateAtOrAboveOracleRateIsAtLeastOne`<br>At pR at or above oR, the funding rate an expansion quotes is at least one, and one at equality. | <a href="./confs/MetaVifi/MetaVifi_high_level_expansion/high_level_expansion_steps_rate_at_or_above.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-46](./specs/MetaVifi/MetaVifi_high_level_vault/MetaVifi_high_level_vault_ledger_doors_no_usdc.spec#L14-L23) `hlMvVaultLedgerDoorsMoveNoUsdc`<br>The vault's manager fee, reservation and release move no USDC in or out of any account. | <a href="./confs/MetaVifi/MetaVifi_high_level_vault/high_level_vault_ledger_doors_no_usdc.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-HL-47](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_exit_book_step_gross.spec#L8-L24) `hlMvTheExactOutExitBookStepTakesTheGrossAndBooksItsFee`<br>An exact-out exit's book step takes the gross from the escrow and books what it keeps back as fees. | <a href="./confs/MetaVifi/MetaVifi_high_level/high_level_exit_book_step_gross.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-53](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_deployable_bound.spec#L34-L51) `hlMvARegistrationPastTheDeployableFloatIsRefused`<br>A registration that commits more than the deployable float is refused. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_deployable_bound.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-58](./specs/MetaVifi/MetaVifi_high_level_float/MetaVifi_high_level_reserved_float_draw.spec#L10-L21) `hlMvALossPastTheVaultClaimLeavesTheReservedFloatDrawable`<br>With the libraries as written, a loss past the vault's claim leaves the reserved float drawable. | <a href="./confs/MetaVifi/MetaVifi_high_level_float/high_level_reserved_float_draw_admitted.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Issue #39](#issue-audit-39), acknowledged remainder |
| [MV-HL-65](./specs/MetaVifi/MetaVifi_high_level_depth/MetaVifi_high_level_depth_addition_mint_legs.spec#L8-L26) `hlMvDepthAdditionMintsAtTheOracleRateAndFundingRate`<br>A depth addition mints FT at the oracle rate and RT at the funding rate within the headroom cap. | <a href="./confs/MetaVifi/MetaVifi_high_level_depth/high_level_depth_addition_mint_legs.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-HL-71](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_round_trip_full_point.spec#L41-L54) `hlMvAConversionInARoundTripMovesAtMostThePriorExcess`<br>A conversion between a contraction and an expansion of its dollars moves at most the prior excess. | <a href="./confs/MetaVifi/MetaVifi_high_level/high_level_round_trip_full_point.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-HL-71a](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_round_trip_full_point_two_doors.spec#L5-L21) `hlMvAConversionAfterAContractionMovesAtMostThePriorExcess`<br>A conversion right after a contraction of one FT moves at most the prior excess. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/MetaVifi/MetaVifi_high_level/high_level_round_trip_full_point_two_doors.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> [Issue #31](#issue-audit-31) |
| [MV-HL-72](./specs/MetaVifi/MetaVifi_high_level_vault/MetaVifi_high_level_vault_liquidity_backing.spec#L14-L25) `hlMvAnUnbookedLossNeverLowersTheBackingBelowTheHeldReservation`<br>An unbooked loss never lowers the liquidity report's backing below the reservation the float holds. | <a href="./confs/MetaVifi/MetaVifi_high_level_vault/high_level_vault_liquidity_backing_admitted.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Issue #39](#issue-audit-39), acknowledged remainder |
| [MV-HL-73](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_books_paid_in.spec#L15-L34) `hlMvRegistrationRaisesTheBooksByNoMoreThanTheUsdcPaidIn`<br>A registration raises the float and the new currency's books by at most the USDC paid in for it. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_books_paid_in.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-80](./specs/MetaVifi/MetaVifi_math_exit/MetaVifi_exitmath_print_pool_lemmas.spec#L7-L17) `exitMathSizesUnderTwoWeiShortOfTheRootAtThePrintPool`<br>At the print point's pool, ExitMath sizes an exit under two wei short of its exact root. | <a href="./confs/MetaVifi/MetaVifi_math_exit/exitmath_print_pool_lemmas.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-HL-82](./specs/MetaVifi/MetaVifi_math_exit/MetaVifi_exitmath_print_pool_lemmas.spec#L19-L28) `exitMathSizesUnderOneWeiPastTheRootAtThePrintPool`<br>At the print point's pool, ExitMath sizes an exit under one wei past its exact root. | <a href="./confs/MetaVifi/MetaVifi_math_exit/exitmath_print_pool_lemmas.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-HL-95b](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_gate_from_last_step.spec#L10-L32) `hlMvARecoveredClockReleasesTheWholeWindowGateOneGraceWindowAfterItsLastStep`<br>A clock back above its floor with no termination due releases the gate a grace window after its last step. | <a href="./confs/MetaVifi/MetaVifi_termination_theta/theta_clock_slice_gate_from_last_step.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-HL-99](./specs/MetaVifi/MetaVifi_high_level_vault/MetaVifi_high_level_custody_exact_ask.spec#L11-L33) `hlMvAnExactlyPaidPayerDoorWithNoWriteOffKeepsTheCustodySlack`<br>An exactly paid payer function that writes off no watermark keeps the custody slack. | <a href="./confs/MetaVifi/MetaVifi_high_level_vault/high_level_custody_exact_ask_claim_fiat.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-100](./specs/MetaVifi/MetaVifi_high_level_vault/MetaVifi_high_level_custody_exact_ask.spec#L35-L56) `hlMvAnExactlyPaidPayerDoorWritesOffNoWatermark`<br>An exactly paid payer function writes off no venue's watermark above its pull. | <a href="./confs/MetaVifi/MetaVifi_high_level_vault/high_level_custody_exact_ask_claim_fiat.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-101](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_fiat_claim_order.spec#L8-L32) `hlMvTwoFiatClaimsPayEachClaimantTheSameInEitherOrder`<br>Two fiat claims from one state pay each claimant the same in either order, up to one USDC unit. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_fiat_claim_order.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-HL-103](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_round_trip_desk_off.spec#L20-L35) `hlMvAContractionOfAnExpansionsFtWithTheDeskOffReturnsNoMoreUsdcThanItPaid`<br>With the OTC desk off, a caller contracting the FT its expansion just returned, in one block, gets back no more USDC than the expansion took. | <a href="./confs/MetaVifi/MetaVifi_high_level/high_level_round_trip_desk_off.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-HL-105](./specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_expansion_steps_funded_at_or_above.spec#L8-L16) `hlMvTheFundedRedemptionAtLeastOneIsAtLeastTheDollars`<br>At a funding rate of one or more, an expansion's funded RT is at least the dollars paid in. | <a href="./confs/MetaVifi/MetaVifi_high_level_expansion/high_level_expansion_steps_funded_at_or_above.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-HL-106](./specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_expansion_headroom_at_or_above.spec#L9-L27) `hlMvExpansionAtOrAboveOracleRateNeverRaisesHeadroom`<br>An expansion at a books' rate at or above the oracle's never raises headroom. | <a href="./confs/MetaVifi/MetaVifi_high_level_expansion/high_level_expansion_headroom_at_or_above.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |

#### Unit Tests

| Properties | Status |
|---|---|
| [MV-UT-01](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice.spec#L8-L15) `utMvTheMarkNeverRaisesTheFloat`<br>The yield mark never hands back more loss-absorbing float than it was given. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-01a](./specs/MetaVifi/MetaVifi_yield_and_loss_order/MetaVifi_waterfall_slice_step_order.spec#L7-L21) `utMvTheLossStepNeverRaisesAHubAFeeShareOrTheFloat`<br>In one venue's loss step, no hub or vault fee share rises, and neither does the float. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_order/waterfall_slice_step_order.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-01b](./specs/MetaVifi/MetaVifi_yield_and_loss_order/MetaVifi_waterfall_slice_step_order.spec#L23-L41) `utMvTheGainStepMovesOnlyEscrowsUp`<br>One venue's gain step keeps the hubs, vault fee shares, rent books and float, and lowers no escrow. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_order/waterfall_slice_step_order.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-01c](./specs/MetaVifi/MetaVifi_yield_and_loss_order/MetaVifi_waterfall_slice_step_order.spec#L43-L60) `utMvTheLossStepKeepsTheTerminatedFlagsAndBothLists`<br>One venue's loss step moves no terminated flag and neither the currency list nor the venue list. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_order/waterfall_slice_step_order_frame.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-01d](./specs/MetaVifi/MetaVifi_yield_and_loss_order/MetaVifi_waterfall_slice_step_order.spec#L62-L79) `utMvTheGainStepKeepsTheTerminatedFlagsAndBothLists`<br>One venue's gain step moves no terminated flag and neither the currency list nor the venue list. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_order/waterfall_slice_step_order_frame.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-01e](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_pending_step.spec#L20-L47) `utMvThePendingCreditMovesOnlyLiveEscrowsUp`<br>The pending credit raises only live escrows: hubs, fee shares, rent books, flags and lists stay. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_pending_step.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-01f](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_pending_step.spec#L49-L60) `utMvThePendingCreditKeepsTheFloatAndAddsNoShortfall`<br>The pending credit after the venue loop keeps the float and adds nothing to the shortfall. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_pending_step.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-02](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice.spec#L17-L29) `utMvTheMarkNeverWritesDownTheRentBook`<br>A yield mark never writes down a Guarantors' rent book. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-UT-03](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice.spec#L31-L44) `utMvTheMarkSpendsTheFloatBeforeAnyHub`<br>A yield mark writes down a currency's hub only once the vault's loss-absorbing float is spent. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-06](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice.spec#L46-L69) `utMvTheMarkReturnsAShortfallOnlyPastTheVaultClaim`<br>A yield mark returns a shortfall only once the float, each live hub and each fee share are spent. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-06a](./specs/MetaVifi/MetaVifi_yield_and_loss_order/MetaVifi_waterfall_slice_step_order_claim.spec#L5-L22) `utMvTheLossStepReturnsAShortfallOnlyPastTheVaultClaim`<br>When one venue's loss step returns a shortfall, the float and every live hub and fee share are zero. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_order/waterfall_slice_step_order_claim_principal.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-07](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice.spec#L71-L94) `utMvTheMarkLeavesATerminatedCurrencysBooksAlone`<br>A yield mark never moves a terminated currency's hub, vault fee share or escrow. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-07a](./specs/MetaVifi/MetaVifi_yield_and_loss_order/MetaVifi_waterfall_slice_step_order_claim.spec#L24-L39) `utMvTheLossStepLeavesATerminatedCurrencysBooksAlone`<br>One venue's loss step never moves a terminated currency's hub, vault fee share or escrow. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_order/waterfall_slice_step_order_claim_principal.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-07b](./specs/MetaVifi/MetaVifi_yield_and_loss_order/MetaVifi_waterfall_slice_step_order_claim.spec#L41-L53) `utMvTheGainStepLeavesATerminatedCurrencysBooksAlone`<br>One venue's gain step never moves a terminated currency's escrow. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_order/waterfall_slice_step_order_claim_principal.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-08](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice.spec#L10-L29) `utMvTheMarkKeepsASilentVenuesWatermark`<br>A yield mark keeps a listed venue's watermark when the venue fails its value or price-time read. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-09](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice.spec#L31-L53) `utMvTheMarkRaisesAWatermarkNoHigherThanTheValueRead`<br>A yield mark raises a venue's watermark no higher than the value it read, over distinct currencies. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-09a](./specs/MetaVifi/MetaVifi_yield_and_loss_order/MetaVifi_waterfall_slice_step_order.spec#L81-L94) `utMvTheLossStepNeverRaisesAWatermark`<br>One venue's loss step never raises its watermark and leaves every other venue's watermark as it was. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_order/waterfall_slice_step_order.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-09b](./specs/MetaVifi/MetaVifi_yield_and_loss_order/MetaVifi_waterfall_slice_step_order.spec#L96-L113) `utMvTheGainStepRaisesAWatermarkNoHigherThanTheValueRead`<br>In one venue's gain step its watermark rises at most to the value read, and no other one moves. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_order/waterfall_slice_step_order_watermark_loop2.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-10](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_properties.spec#L15-L27) `utMvRemoveDepthAsksAtMostThePoolReserveAWholeExitDoesNotNeed`<br>A removal asks at most the pre-pull pool reserve less what an exit of all circulating fiat buys. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-11a](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_fixed.spec#L11-L25) `utMvBreachTimeHoldsWhileAPauseRunsBelowTheFloor`<br>Below the floor, while either pause runs, a theta clock's breach time stays fixed. | <a href="./confs/MetaVifi/MetaVifi_termination_theta/theta_clock_slice_fixed.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-12](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice.spec#L6-L15) `utMvTheOpeningStepIsNeverDue`<br>Termination is never due at the step that opens a breach record. | <a href="./confs/MetaVifi/MetaVifi_termination_theta/theta_clock_slice.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-13a](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_fixed.spec#L27-L40) `utMvARecordClearsOnlyAtAZeroBreachTime`<br>A breach record clears only when its net breach time reads zero. | <a href="./confs/MetaVifi/MetaVifi_termination_theta/theta_clock_slice_fixed.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-14](./specs/MetaVifi/MetaVifi_math/MetaVifi_delta_slice.spec#L14-L28) `utMvOpeningTheVpammPositionSettlesBothLegs`<br>Opening the vpAMM position leaves both of the protocol's open PoolManager balances unchanged. | <a href="./confs/MetaVifi/MetaVifi_math/delta_slice.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-15](./specs/MetaVifi/MetaVifi_math/MetaVifi_delta_slice.spec#L30-L44) `utMvAddingVpammDepthSettlesBothLegs`<br>Adding to the vpAMM position leaves both of the protocol's open PoolManager balances unchanged. | <a href="./confs/MetaVifi/MetaVifi_math/delta_slice.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-16](./specs/MetaVifi/MetaVifi_math/MetaVifi_delta_slice.spec#L46-L60) `utMvPullingFromTheVpammSettlesBothLegs`<br>A pull from the vpAMM position leaves both of the protocol's open PoolManager balances unchanged. | <a href="./confs/MetaVifi/MetaVifi_math/delta_slice.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-17](./specs/MetaVifi/MetaVifi_math/MetaVifi_delta_slice.spec#L62-L76) `utMvRemovingDepthSettlesBothLegs`<br>A depth removal leaves both of the protocol's open PoolManager balances unchanged. | <a href="./confs/MetaVifi/MetaVifi_math/delta_slice.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-18](./specs/MetaVifi/MetaVifi_math/MetaVifi_varq_delta_slice.spec#L14-L29) `utMvSellingRedemptionOnTheVpammSettlesBothLegs`<br>A vpAMM sale of RT leaves both of the protocol's open PoolManager balances unchanged. | <a href="./confs/MetaVifi/MetaVifi_math/varq_delta_slice.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-19](./specs/MetaVifi/MetaVifi_math/MetaVifi_varq_delta_slice.spec#L31-L46) `utMvBuyingRedemptionOnTheVpammSettlesBothLegs`<br>A vpAMM buy of RT leaves both of the protocol's open PoolManager balances unchanged. | <a href="./confs/MetaVifi/MetaVifi_math/varq_delta_slice.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-22](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L724-L736) `utMvAPauseOfZeroReleasesAtOnce`<br>A pause of zero length releases its scope at once. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-23](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_legs_run.spec#L56-L79) `utMvClaimFiatBurnsAndPaysOnlyTheCaller`<br>A fiat claim burns the caller's FT it names and pays the caller its USDC, touching no other holder. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_claim_caller.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-24](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice.spec#L17-L34) `utMvAStepIntoAStretchBelowIsNeverDue`<br>While a breach record cures, a step into a stretch below after time above is never due at that step. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <a href="./confs/MetaVifi/MetaVifi_termination_theta/theta_clock_slice_fixed_dip.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> [Issue #34](#issue-audit-34) |
| [MV-UT-24a](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_fixed_dip.spec#L21-L37) `utMvAStepIntoAStretchBelowIsNeverDueOnTheFixedClock`<br>On the fixed clock, a step into a stretch below after time above is never due at that step. | <a href="./confs/MetaVifi/MetaVifi_termination_theta/theta_clock_slice_fixed_dip.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-24b](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_saved_total.spec#L17-L32) `utMvAStepIntoAStretchBelowAfterTimeAboveIsNeverDue`<br>While a breach record cures, the saved total in the window, a dip after time above is never due. | <a href="./confs/MetaVifi/MetaVifi_termination_theta/theta_clock_slice_saved_total.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-25](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_properties.spec#L29-L51) `utMvRemoveDepthKeepsTheCirculatingFiat`<br>A depth removal keeps the fiat tokens in circulation, the supply less the PoolManager's and the parked ones: it moves the parked fiat by what it pulls from the pool less what it burns. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-26a](./specs/MetaVifi/MetaVifi_swaps/MetaVifi_collect_slice.spec#L5-L13) `utMvTheCollectStepReturnsOnlyWithTheAskHeld`<br>For any token, the collect step returns only once the core holds its ask above what it held before. | <a href="./confs/MetaVifi/MetaVifi_swaps/collect_slice.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-27](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice.spec#L13-L34) `utMvForwardFillBooksExactlyItsFill`<br>A forward fill keeps both supplies and the pool's RT book, booking exactly its USDC in and FT out. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_forward_books.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-28](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice.spec#L36-L56) `utMvReverseFillBooksExactlyItsFill`<br>A reverse fill keeps both supplies and the pool's RT book, booking exactly its FT in and USDC out. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_reverse_books.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-29](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice.spec#L58-L76) `utMvAStaleRateFillsNothing`<br>On a stale rate none of the four fills fills anything or moves a book. | <a href="./confs/MetaVifi/MetaVifi_otc_stale_rate/otc_slice_stale_rate.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-30](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice.spec#L78-L99) `utMvForwardExactOutFillReturnsItsExcess`<br>An exact-out forward fill books like exact-in, delivers at most its target, the rest staying parked. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_forward_exact_out.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-31](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice.spec#L101-L123) `utMvReverseExactOutFillReturnsItsExcess`<br>An exact-out reverse fill books like exact-in, pays at most its target, the rest staying in the hub. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_reverse_exact_out.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-32](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice.spec#L125-L135) `utMvForwardFillKeepsTheParkedFiatOverItsFloor`<br>A forward fill that fills leaves the parked fiat at or above the level the fill holds back. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_forward_floor.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-33](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice.spec#L137-L155) `utMvForwardFillAccruesTheGuarantorsShare`<br>The rent index gains exactly the Guarantors' cut of a forward fill's fee, over the live shares. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_forward_rent.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-35](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_rate_and_headroom.spec#L15-L35) `utMvRemoveDepthKeepsTheRateAndTheHeadroom`<br>A depth removal lowers neither the protocol rate nor the headroom, which rises one unit at most. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_rate_and_headroom.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-35b](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_rate_part.spec#L26-L43) `utMvRemoveDepthNeverLowersTheProtocolRate`<br>The protocol rate, FT supply over RT supply, never falls in a depth removal. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_rate_part.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-35c](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_headroom_part.spec#L5-L19) `utMvRemoveDepthLeavesTheHeadroomAsItWasOrOneUnitHigher`<br>The headroom never falls in a depth removal and rises one unit at most. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_headroom_part.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-36](./specs/MetaVifi/MetaVifi_yield_and_loss_order/MetaVifi_waterfall_slice_step_order.spec#L115-L134) `utMvTheGainStepBooksNoMoreThanTheReadBackingCovers`<br>One venue's gain step books no more than its venue's rise and no more than the read backing covers. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_order/waterfall_slice_step_order_backing_cap_loop2.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-36b](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_backing_part.spec#L25-L40) `utMvTheGainStepBooksNoMoreThanTheRoomTheBackingLeaves`<br>A gain step books a gain only within the read backing minus the books held before the step. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_backing_part_loop2.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-36c](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_watermark_rise_part.spec#L25-L40) `utMvTheGainStepRaisesItsWatermarkByExactlyWhatItReturns`<br>A gain step's returned sum is exactly how far its venue's watermark rises. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_watermark_rise_part_loop2.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-37](./specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice.spec#L10-L26) `utMvAZeroCapVenueReadsNoGain`<br>With both stand-in venues listed, a zero-cap venue's trusted read gives at most its watermark. | <a href="./confs/MetaVifi/MetaVifi_venues_ayc/ayc_cap_slice_zero_cap_read.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-38](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_redemption.spec#L7-L24) `utMvTheMarkNeverTakesEscrowBelowTheRedemptionSupply`<br>A yield mark never takes a live currency's escrow below its redemption supply's dollar value. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_redemption_supply.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-38b](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_redemption_loss_step.spec#L7-L23) `utMvTheLossStepKeepsALiveEscrowOverTheRedemptionSupply`<br>A live currency's escrow still covers its RT supply after one venue's loss step. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_redemption_loss_step_principal.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-46](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice.spec#L159-L171) `utMvReverseFillLowersTheHubByItsGrossDollars`<br>A reverse fill lowers the hub by exactly the gross dollars its fiat buys, rounded down. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_reverse_bounds.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-47a](./specs/MetaVifi/MetaVifi_yield_and_loss_order/MetaVifi_waterfall_slice_step_order_loss_bounds_principal_run.spec#L9-L30) `utMvACoveredLossStepCompletesAndClearsOnlyAnEmptyMark`<br>One venue's loss step that the read backing covers completes, books nothing and keeps the venue's mark, but clears the mark of an empty venue. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_order/waterfall_slice_step_order_loss_bounds_principal.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-48](./specs/MetaVifi/MetaVifi_yield_and_loss_order/MetaVifi_waterfall_slice_step_order_loss_bounds.spec#L7-L20) `utMvTheLossStepBooksNoMoreThanItsVenuesFall`<br>One venue's loss step books no more than its venue's fall below the watermark. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_order/waterfall_slice_step_order_loss_bounds.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-49](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice.spec#L173-L192) `utMvAFillRaisesTheFeeBooksByExactlyItsFee`<br>Each fill raises the vault's and the Guarantors' fee books by exactly its fee, rounded up. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_reverse_bounds.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-50](./specs/MetaVifi/MetaVifi_math/MetaVifi_math_slice_genesis.spec#L51-L66) `utMvGenesisParksTheMintLessThePoolSeedAndTheIssuer`<br>Construct parks exactly the fiat it mints less the vpAMM seed and the Issuer's fiat. | <a href="./confs/MetaVifi/MetaVifi_math/math_slice_genesis_parked.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-51](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice_rent_index.spec#L8-L18) `utMvAFillNeverLowersTheRentIndex`<br>None of the desk's four fills lowers the currency's rent index. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_rent_index.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-52](./specs/MetaVifi/MetaVifi_high_level_float/MetaVifi_high_level_hub_and_venue.spec#L8-L37) `utMvAHubMoveShiftsExactlyItsAmount`<br>A hub move shifts exactly its amount between the float, the hub and the escrow, and moves no USDC. | <a href="./confs/MetaVifi/MetaVifi_high_level_float/high_level_hub_moves.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-53](./specs/MetaVifi/MetaVifi_high_level_vault/MetaVifi_high_level_fee_split.spec#L8-L19) `utMvAFeeWithNoLiveShareGoesWhollyToTheVault`<br>With no live Guarantor share, the fee split hands the whole fee to the vault's book. | <a href="./confs/MetaVifi/MetaVifi_high_level_vault/high_level_fee_split.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-54](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_parked_first.spec#L13-L22) `utMvRemoveDepthTheParkedBooksCoverLeavesThePool`<br>A depth removal the parked books cover leaves the pool's position as it was. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_parked_first.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-55](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_hub_move.spec#L21-L33) `utMvRemoveDepthMovesItsDollarsFromTheEscrowToTheHub`<br>A depth removal moves exactly the dollars it exercises from the escrow to the hub. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_hub_move.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-56](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_books_clear.spec#L8-L21) `utMvRegistrationOpensWithItsBooksClearAndTheBufferInEscrow`<br>A registration opens with empty fee books, no lock and no close, the buffer in its escrow. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_books_clear.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-59](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_contraction_books_sum.spec#L8-L27) `utMvContractionPaysOutOfTheBooksWithItsFeeRoundedUp`<br>A contraction lowers the escrow, hub and fee books by exactly its payout, its fee rounded up. | <a href="./confs/MetaVifi/MetaVifi_high_level/high_level_contraction_books_sum.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-59a](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_contraction_top_up.spec#L11-L29) `utMvAContractionsVenueTopUpLeavesItsCurrencysBooks`<br>A contraction's venue top-up moves none of its currency's escrow, hub, fee or rent books. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_contraction_top_up.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-61](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_gain_backing.spec#L8-L27) `utMvASilentVenueFundsNoGainOnAnotherVenue`<br>With the first venue silent, a mark books no gain unless what it read tops float and manager fees. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice_gain_backing.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-64](./specs/MetaVifi/MetaVifi_raise/MetaVifi_raise_slice_first_ask.spec#L8-L25) `utMvTheRaiseFirstAsksTheFirstCurrencyItsShare`<br>The raise first asks the first registered currency for its capacity share of the loss, capped. | <a href="./confs/MetaVifi/MetaVifi_raise/raise_slice_first_ask.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-67](./specs/MetaVifi/MetaVifi_raise/MetaVifi_raise_slice_close_covered.spec#L8-L19) `utMvNoForcedCloseWhileTheClaimCoversTheLoss`<br>A forced termination closes nothing while the vault's claim covers the unbooked loss. | <a href="./confs/MetaVifi/MetaVifi_raise/raise_slice_close_covered.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-69](./specs/MetaVifi/MetaVifi_yield_and_loss_order/MetaVifi_waterfall_slice_step_order_split.spec#L40-L63) `utMvTheGainStepSplitsInProportionToEscrow`<br>Each live currency gets its floored escrow share of a gain step, over distinct currencies. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_order/waterfall_slice_step_order_split_gain.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-71](./specs/MetaVifi/MetaVifi_swaps/MetaVifi_exit_out_slice_books.spec#L17-L35) `utMvAnExactOutExitBooksTheGrossOfItsTarget`<br>With the desk off, an exact-out exit lowers the escrow by its target's gross and books the fee. | <a href="./confs/MetaVifi/MetaVifi_swaps/exit_out_slice_books.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-73](./specs/MetaVifi/MetaVifi_high_level_depth/MetaVifi_high_level_depth_addition_circulating.spec#L8-L22) `utMvDepthAdditionKeepsTheCirculatingFiat`<br>A depth addition keeps the circulating fiat, the supply less the PoolManager's and the parked fiat. | <a href="./confs/MetaVifi/MetaVifi_high_level_depth/high_level_depth_addition_circulating.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-74](./specs/MetaVifi/MetaVifi_high_level_depth/MetaVifi_high_level_depth_addition_hub_to_escrow.spec#L8-L24) `utMvDepthAdditionMovesItsAmountFromTheHubIntoTheEscrow`<br>A depth addition moves exactly its amount from the hub into the escrow and books no fee. | <a href="./confs/MetaVifi/MetaVifi_high_level_depth/high_level_depth_addition_hub_to_escrow.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-76](./specs/MetaVifi/MetaVifi_termination/MetaVifi_termination_exercise_slice.spec#L7-L22) `utMvTerminationExercisePaysTheHubADollarPerBurnedRedemptionToken`<br>A termination's exercise pays the hub one escrow dollar per redemption token burned, rounded down. | <a href="./confs/MetaVifi/MetaVifi_termination/termination_exercise_slice.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-77](./specs/MetaVifi/MetaVifi_high_level_vault/MetaVifi_high_level_fee_split_shares.spec#L8-L20) `utMvAFeeSplitWithLiveSharesGivesTheVaultItsShareRoundedDown`<br>A fee split with live shares gives the vault its share rounded down and the Guarantors the rest. | <a href="./confs/MetaVifi/MetaVifi_high_level_vault/high_level_fee_split_shares.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-78](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_exit_book_step_payout.spec#L8-L23) `utMvTheExactInExitBookStepPaysAtMostTheNetDollars`<br>An exact-in exit's book step pays at most its net dollars, for a fee rate of at most one whole. | <a href="./confs/MetaVifi/MetaVifi_high_level/high_level_exit_book_step_payout.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-79](./specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_expansion_mint_rounding.spec#L9-L28) `utMvAnExpansionWithTheDeskOffMintsItsFiatRoundedDown`<br>An expansion with the desk off mints at most its net dollars' worth of fiat at the oracle rate. | <a href="./confs/MetaVifi/MetaVifi_high_level_expansion/high_level_expansion_mint_rounding_bracket.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-80](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_capacity_terminated.spec#L20-L27) `utMvALiquidCapacityIsZeroOnceTerminated`<br>A terminated currency's liquid capacity is zero. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_capacity_terminated.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-81](./specs/MetaVifi/MetaVifi_raise/MetaVifi_raise_slice_capacity_total.spec#L13-L29) `utMvTheCapacityTotalSumsTheRegistry`<br>The total liquid capacity is the sum of every registered currency's liquid capacity. | <a href="./confs/MetaVifi/MetaVifi_raise/raise_slice_capacity_total.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-82](./specs/MetaVifi/MetaVifi_high_level_vault/MetaVifi_high_level_curator_defend_uncharged.spec#L8-L20) `utMvACuratorsDefendChargesNothingToTheWindow`<br>A Curator's defend from the hub charges nothing to its currency's defend window. | <a href="./confs/MetaVifi/MetaVifi_high_level_vault/high_level_curator_defend_uncharged.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-84](./specs/MetaVifi/MetaVifi_termination/MetaVifi_termination_close_slice.spec#L6-L17) `utMvTerminationCloseKeepsTheSmallerOfTheEscrowAndTheClaim`<br>A termination's close keeps the smaller of the escrow and the holders' claim, rounded up. | <a href="./confs/MetaVifi/MetaVifi_termination/termination_close_slice.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-89](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_exit_rate_rise_exact_in.spec#L31-L51) `utMvTheExactInExitRaisesTheProtocolRateByUnderOneTokenPlusItsExercise`<br>An exact-in exit raises the protocol rate by under one token plus its exercise, over the RT left. | <a href="./confs/MetaVifi/MetaVifi_high_level/high_level_exit_rate_rise_exact_in.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-90](./specs/MetaVifi/MetaVifi_raise/MetaVifi_raise_slice_watermark_lowering.spec#L13-L26) `utMvARaiseLowersAWatermarkOnlyToATrustedLiveValue`<br>A raise lowers a venue's watermark only below a trusted loss, and never under its live value. | <a href="./confs/MetaVifi/MetaVifi_raise/raise_slice_watermark_lowering.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-91](./specs/MetaVifi/MetaVifi_raise/MetaVifi_raise_slice_watermark_total.spec#L12-L28) `utMvARaiseLowersTheWatermarksByNoMoreThanItRealized`<br>A raise's write-down lowers any three venues' watermarks, in sum, by no more than it realized. | <a href="./confs/MetaVifi/MetaVifi_raise/raise_slice_watermark_total.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-95](./specs/MetaVifi/MetaVifi_raise/MetaVifi_raise_slice_asks_in_order.spec#L29-L64) `utMvTheRaiseFirstAsksEachDistinctCurrencyItsCappedShare`<br>A raise first asks each distinct currency its share of the need, capped by capacity and the rest. | <a href="./confs/MetaVifi/MetaVifi_raise/raise_slice_asks_in_order.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-98](./specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_expansion_steps_dust_headroom.spec#L8-L18) `utMvAFundingRateAboveOneNeedsHeadroomAboveTheDustBar`<br>A funding rate above one needs headroom above a billionth of the redemption supply. | <a href="./confs/MetaVifi/MetaVifi_high_level_expansion/high_level_expansion_steps_dust_headroom.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-99](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_exit_rate_rise_exact_out.spec#L31-L51) `utMvTheExactOutExitRaisesTheProtocolRateByUnderOneTokenPlusItsExercise`<br>An exact-out exit raises the protocol rate by under one token plus its exercise, over the RT left. | <a href="./confs/MetaVifi/MetaVifi_high_level/high_level_exit_rate_rise_exact_out.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-100](./specs/MetaVifi/MetaVifi_math/MetaVifi_math_slice_genesis_debit.spec#L5-L24) `utMvAGenesisDebitsNineTenthsOfTheProvisionWithinTwoUnits`<br>A genesis debits the float at most nine tenths of the provision and less than two units below it. | <a href="./confs/MetaVifi/MetaVifi_math/math_slice_genesis_debit.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-101](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_asks.spec#L8-L26) `utMvAPayoutAsksTheFirstVenueWithinItsShortfallValueAndReport`<br>A payout asks the first venue no more than the shortfall past idle, its value or a nonzero report. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice_fund_asks.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-103](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_status_frozen.spec#L8-L32) `utMvASilentVenueCountsInTheFrozenSumExactlyInsideItsWindow`<br>A silent venue counts in the frozen sum exactly while its positive window is open or unstamped. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_status_frozen.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-106](./specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_expansion_steps_zero_rate.spec#L8-L13) `utMvTheFundingRateRefusesAZeroReferenceRate`<br>The funding rate refuses a zero reference rate rather than price at it. | <a href="./confs/MetaVifi/MetaVifi_high_level_expansion/high_level_expansion_steps_zero_rate.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-107](./specs/MetaVifi/MetaVifi_math/MetaVifi_math_slice_gross_up.spec#L5-L15) `utMvGrossUpIsTheLeastGrossWhoseNetIsExact`<br>GrossUp returns the least gross whose net after the rounded-up fee is exactly the net asked. | <a href="./confs/MetaVifi/MetaVifi_math/math_slice_gross_up.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-108](./specs/MetaVifi/MetaVifi_math_funded_rate/MetaVifi_math_slice_funded_rate_cap.spec#L5-L17) `utMvTheFundedRedemptionIsAtMostTheDollarsTimesTheFundingRate`<br>A mint's redemption leg is at most its funded dollars times the funding rate, the rest at par. | <a href="./confs/MetaVifi/MetaVifi_math_funded_rate/math_slice_funded_rate_cap.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-109a](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_fixed.spec#L42-L57) `utMvADipWithinOneTimestampKeepsTheRecovery`<br>A dip below the floor that starts and ends at one timestamp keeps the recovery it interrupted. | <a href="./confs/MetaVifi/MetaVifi_termination_theta/theta_clock_slice_fixed.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-110a](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_fixed.spec#L59-L79) `utMvADipAddsItsLengthToTheSavedTotal`<br>A dip below the floor with no pause running adds exactly its length to the saved total, after the recovery it cut, capped at the grace window. | <a href="./confs/MetaVifi/MetaVifi_termination_theta/theta_clock_slice_fixed.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-111a](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_fixed.spec#L81-L101) `utMvALiftSavesItsBreachTimeAndNeverRaisesIt`<br>A lift above the floor saves the breach time it reached, capped at the grace window, and the breach time never rises after it. | <a href="./confs/MetaVifi/MetaVifi_termination_theta/theta_clock_slice_fixed.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-112a](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_fixed.spec#L103-L118) `utMvAStepIntoAStretchBelowKeepsTheBreachTimeOnTheFixedClock`<br>On the fixed clock, while a breach record cures, a step below the floor keeps its breach time. | <a href="./confs/MetaVifi/MetaVifi_termination_theta/theta_clock_slice_fixed.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-114](./specs/MetaVifi/MetaVifi_math/MetaVifi_rate_slice_floor.spec#L7-L16) `utMvTheProtocolRateIsTheSupplyRatioFloored`<br>The protocol rate is the FT supply over the RT supply times 10^18, rounded down. | <a href="./confs/MetaVifi/MetaVifi_math/rate_slice_floor.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-115](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_repause.spec#L9-L19) `utMvAPauseChangeKeepsTheBreachTimeEarned`<br>A pause change keeps the breach time a clock has earned, whatever the new deadlines. | <a href="./confs/MetaVifi/MetaVifi_termination_theta/theta_clock_slice_repause.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-116](./specs/MetaVifi/MetaVifi_math_funded_rate/MetaVifi_math_slice_funded_rate_floor.spec#L5-L18) `utMvAFundedRedemptionBelowParIsTheDollarsTimesTheFundingRate`<br>Below par, a mint's redemption leg is its funded dollars times lambda, rounded down, plus the rest at par. | <a href="./confs/MetaVifi/MetaVifi_math_funded_rate/math_slice_funded_rate_floor.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-117](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_hub_stage.spec#L5-L20) `utMvTheHubStageTakesAtMostItsNeedFromLiveHubsOnly`<br>The hub stage of a loss takes at most its need, from live hubs only, and moves no other book. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_hub_stage.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-123](./specs/MetaVifi/MetaVifi_raise/MetaVifi_raise_slice_terminated_close.spec#L8-L17) `utMvAForcedTerminationNeverClosesATerminatedCurrency`<br>A forced termination never closes a currency that is already terminated. | <a href="./confs/MetaVifi/MetaVifi_raise/raise_slice_terminated_close.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-125](./specs/MetaVifi/MetaVifi_termination/MetaVifi_termination_exercise_rate.spec#L28-L44) `utMvTerminationExerciseNeverLowersTheProtocolRate`<br>A termination's exercise, at the rate it reads, never lowers the protocol rate. | <a href="./confs/MetaVifi/MetaVifi_termination/termination_exercise_rate.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-126](./specs/MetaVifi/MetaVifi_termination/MetaVifi_termination_exercise_rate.spec#L46-L65) `utMvTerminationExerciseRaisesTheProtocolRateByUnderOneTokenPlusItsBurn`<br>A termination's exercise lifts the protocol rate by under one token plus its burn, over the RT left. | <a href="./confs/MetaVifi/MetaVifi_termination/termination_exercise_rate.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-127](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_gain_no_live.spec#L9-L28) `utMvAMarkWithNoLiveCurrencyBooksAGainItReads`<br>With no live currency, a mark books a gain its one venue reads and the backing covers. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_gain_no_live.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Issue #17](#issue-audit-17), acknowledged |
| [MV-UT-127a](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_gain_no_live_reserve.spec#L12-L31) `utMvAMarkWithNoLiveCurrencyBooksAGainItReadsPastTheReserve`<br>With no live currency, a mark books a gain its venue reads and the backing covers past the reserve. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_gain_no_live_reserve_admitted.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Issue #17](#issue-audit-17), acknowledged |
| [MV-UT-128](./specs/MetaVifi/MetaVifi_yield_and_loss_nav/MetaVifi_nav_slice_no_balance.spec#L38-L49) `utMvNavReadsNoTokenBalance`<br>Nav reads no token balance, the ssAMM's rwaFiat among them. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_nav/nav_slice_no_balance.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-129](./specs/MetaVifi/MetaVifi_yield_and_loss_nav/MetaVifi_residual_slice_outside_balances.spec#L18-L35) `utMvTheBackingComparisonReadsNoBalanceOutsideTheCore`<br>The backing comparison reads no balance held outside the core, the ssAMM's rwaFiat among them. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_nav/residual_slice_outside_balances_principal.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-131](./specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_mint_step_rate.spec#L8-L24) `utMvAMintBelowTheOracleRateNeverLowersTheProtocolRatePastItsFiatFloor`<br>Below the oracle rate a mint never lowers the protocol rate by more than its fiat leg's floor. | <a href="./confs/MetaVifi/MetaVifi_high_level_expansion/high_level_mint_step_rate.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-138](./specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_mint_step_rate_crossing.spec#L8-L24) `utMvAMintFromBelowTheOracleRateNeverCarriesTheProtocolRatePastIt`<br>A mint from below the oracle rate never carries the protocol rate past it, but for its legs' floors. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/MetaVifi/MetaVifi_high_level_expansion/high_level_mint_step_rate_crossing.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> [Issue #2](#issue-audit-2) |
| [MV-UT-138a](./specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_mint_step_rate_held_size_point.spec#L8-L32) `utMvAMintFromBelowTheOracleRateNeverCarriesTheProtocolRatePastItAtTheHeldSizePoint`<br>At one point, a mint from below the oracle rate never ends past it, but for its legs' floors. | <a href="./confs/MetaVifi/MetaVifi_high_level_expansion/high_level_mint_step_rate_held_size_point.conf"><img src="./assets/status/proved-narrowed.svg" alt="✅🔻" title="Proved on a narrowed scene" width="16" height="16"></a> |
| [MV-UT-138d](./specs/MetaVifi/MetaVifi_math/MetaVifi_mint_legs_slice_rate_crossing.spec#L11-L27) `utMvOnTheMintLegsSliceAMintFromBelowTheOracleRateNeverEndsPastIt`<br>A mint from below the oracle rate never ends past it, but for its legs' floors. | <a href="./confs/MetaVifi/MetaVifi_math/mint_legs_slice_rate_crossing.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-138e](./specs/MetaVifi/MetaVifi_math/MetaVifi_mint_legs_slice_rate_crossing.spec#L29-L49) `utMvOnTheMintLegsSliceAMintFromBelowWithinTheRedemptionSupplyNeverEndsPastTheRate`<br>A mint from below, within the redemption supply, never ends past the rate, but for its legs' floors. | <a href="./confs/MetaVifi/MetaVifi_math/mint_legs_slice_rate_crossing.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-138f](./specs/MetaVifi/MetaVifi_math/MetaVifi_mint_legs_slice_rate_crossing.spec#L51-L71) `utMvOnTheMintLegsSliceAMintFromBelowPastTheRedemptionSupplyNeverEndsPastTheRate`<br>A mint from below, past the redemption supply, never ends past the rate, but for its legs' floors. | <a href="./confs/MetaVifi/MetaVifi_math/mint_legs_slice_rate_crossing.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-139](./specs/MetaVifi/MetaVifi_math_exit/MetaVifi_math_slice_exit_root.spec#L7-L17) `utMvAnExitsSizeIsAtMostTheExactSmallerRoot`<br>An exit's size is at most the exact smaller root of its equation, below the RT reserve. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/MetaVifi/MetaVifi_math_exit/math_slice_exit_root.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> [Known issue #373](#issue-373) |
| [MV-UT-140](./specs/MetaVifi/MetaVifi_math/MetaVifi_unit_tests_rho_point.spec#L9-L16) `utMvRhoNeverReadsAboveThePoolsPriceAtOnePoint`<br>Rho never reads above the pool's own price of FT per RT, at one pool price with FT as currency0. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/MetaVifi/MetaVifi_math/unit_tests_rho_point.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> [Issue #30](#issue-audit-30) |
| [MV-UT-140a](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_capacity_delivery.spec#L10-L28) `utMvAWholeCapacityRemovalRaisesItsHubByTheCapacityLessOneUnit`<br>A removal of a currency's whole liquid capacity raises that capacity for its hub, less one raw unit. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_capacity_removal_delivery.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-140b](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_capacity_delivery_split_run.spec#L7-L26) `utMvAWholeCapacityRemovalWithFtFirstRaisesItsHubByTheCapacityLessOneUnit`<br>With FT first in the vpAMM, a whole capacity removal raises its hub by the capacity less one unit. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_capacity_delivery_split.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-140c](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_capacity_delivery_split_run.spec#L28-L47) `utMvAWholeCapacityRemovalWithFtSecondRaisesItsHubByTheCapacityLessOneUnit`<br>With FT second in the vpAMM, a whole capacity removal raises its hub by the capacity less one unit. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_capacity_delivery_split.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-140d](./specs/MetaVifi/MetaVifi_math/MetaVifi_unit_tests_rho_point.spec#L18-L26) `utMvRhoReadsAtMostOneWeiAboveThePoolsPriceAtOnePoint`<br>Rho reads at most one wei above the pool's own price, at one pool price with FT as currency0. | <a href="./confs/MetaVifi/MetaVifi_math/unit_tests_rho_point.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-140e](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_capacity_delivery_split_liquidity_bound.spec#L20-L41) `utMvAWholeCapacityRemovalWithFtFirstAtABoundedLiquidityRaisesItsHubByTheCapacityLessOneUnit`<br>With FT first and the liquidity under 2^96, a whole capacity removal raises its hub by the capacity less one unit. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_capacity_delivery_split_liquidity_bound.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-140f](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_capacity_delivery_split_liquidity_bound.spec#L43-L64) `utMvAWholeCapacityRemovalWithFtSecondAtABoundedLiquidityRaisesItsHubByTheCapacityLessOneUnit`<br>With FT second and the liquidity under 2^96, a whole capacity removal raises its hub by the capacity less one unit. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_capacity_delivery_split_liquidity_bound.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-141](./specs/MetaVifi/MetaVifi_otc_round_trip/MetaVifi_otc_slice_round_trip_print.spec#L8-L27) `utMvAnOtcRoundTripAcrossAPrintPaysOutNoMoreThanItTook`<br>An OTC round trip across one print in the same block pays out no more USDC than it took. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/MetaVifi/MetaVifi_otc_round_trip/otc_slice_round_trip_print.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> [Known issue #375](#issue-375) |
| [MV-UT-141d](./specs/MetaVifi/MetaVifi_otc_round_trip/MetaVifi_otc_slice_round_trip_any_print.spec#L8-L25) `utMvAnOtcRoundTripAcrossAnyPrintPaysOutNoMoreThanItTook`<br>An OTC round trip across any print in the same block pays out no more USDC than it took. | <a href="./confs/MetaVifi/MetaVifi_otc_round_trip/otc_slice_round_trip_any_print.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-142](./specs/MetaVifi/MetaVifi_high_level_depth/MetaVifi_high_level_depth_addition_drained_pool.spec#L7-L27) `utMvDepthAdditionOnADrainedPoolPoolsNothing`<br>A depth addition on a drained pool pools nothing and leaves the pool without liquidity. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/MetaVifi/MetaVifi_high_level_depth/high_level_depth_addition_drained_pool.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> [Known issue #265](#issue-265) |
| [MV-UT-142b](./specs/MetaVifi/MetaVifi_high_level_depth/MetaVifi_high_level_depth_addition_drained_pool_two_units_free_nav.spec#L10-L32) `utMvATwoUnitDepthAdditionOnADrainedPoolPoolsNothingWithTheNavFree`<br>A two-unit depth addition on a drained pool pools nothing and leaves it without liquidity, its NAV check read on a free NAV. | <a href="./confs/MetaVifi/MetaVifi_high_level_depth/high_level_depth_addition_drained_pool_two_units_free_nav.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-143](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_mark_clock.spec#L9-L36) `utMvAMarkStampsASilentVenuesClockAndReturnsTheWatermarksRise`<br>A mark stamps a silent venue's freeze clock once and returns its venues' watermark rise as its gain. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice_mark_clock.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-146](./specs/MetaVifi/MetaVifi_swaps/MetaVifi_collect_slice_callback.spec#L5-L13) `utMvTheCollectStepCallsBackOnlyItsCaller`<br>The collect step an expansion runs asks only its own caller, once, for what the swap owes. | <a href="./confs/MetaVifi/MetaVifi_swaps/collect_slice_callback.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-147](./specs/MetaVifi/MetaVifi_high_level_vault/MetaVifi_high_level_vault_liquidity.spec#L8-L24) `utMvVaultLiquidityAnswersFromTheLiveFloatReservationAndLoss`<br>VaultLiquidity's three answers are computed from the live float, reservation and unbooked loss. | <a href="./confs/MetaVifi/MetaVifi_high_level_vault/high_level_vault_liquidity.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-147a](./specs/MetaVifi/MetaVifi_high_level_vault/MetaVifi_high_level_vault_liquidity_dust.spec#L11-L30) `utMvVaultLiquidityAnswersFromTheLiveFloatReservationAndLossAboveTheDust`<br>VaultLiquidity's three answers come from the live float, the reservation and the unbooked loss, and a loss within the rounding dust counts as none. | <a href="./confs/MetaVifi/MetaVifi_high_level_vault/high_level_vault_liquidity_dust.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-148](./specs/MetaVifi/MetaVifi_yield_and_loss_nav/MetaVifi_rent_accrual_slice_exact.spec#L6-L17) `utMvAccrualRaisesTheRentIndexByExactlyTheGuarantorsShare`<br>One accrual raises the rent index by exactly the Guarantors' share per live share, rounded down. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_nav/rent_accrual_slice_exact.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-149](./specs/MetaVifi/MetaVifi_termination/MetaVifi_termination_close_slice_float.spec#L6-L17) `utMvTerminationCloseKeepsTheFloatPlusTheBooks`<br>A termination's close leaves the float plus the escrow, the hub and the fee book unchanged. | <a href="./confs/MetaVifi/MetaVifi_termination/termination_close_slice_float.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-151a](./specs/MetaVifi/MetaVifi_high_level_depth/MetaVifi_high_level_capacity_genesis_point.spec#L6-L31) `utMvALowerPoolPriceNeverLowersTheCapacityAtTheGenesisPoint`<br>At the genesis point a lower pool price never lowers a live currency's capacity beyond one unit. | <a href="./confs/MetaVifi/MetaVifi_high_level_depth/high_level_capacity_genesis_point_bracket.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Issue #10](#issue-audit-10), acknowledged remainder |
| [MV-UT-151b](./specs/MetaVifi/MetaVifi_high_level_depth/MetaVifi_high_level_capacity_genesis_point_split.spec#L29-L56) `utMvALowerPoolPriceNeverLowersTheCapacityAtTheGenesisPointsPinnedReads`<br>A lower pool price never lowers the capacity beyond one unit at the genesis point's pinned reads. | <a href="./confs/MetaVifi/MetaVifi_high_level_depth/high_level_capacity_genesis_point_split.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Issue #10](#issue-audit-10), acknowledged remainder |
| [MV-UT-151c](./specs/MetaVifi/MetaVifi_high_level_depth/MetaVifi_high_level_capacity_genesis_point_split.spec#L58-L76) `utMvTheGenesisPointsCapacityAtRest`<br>The genesis point's capacity at rest is 38,947.368421 USDC. | <a href="./confs/MetaVifi/MetaVifi_high_level_depth/high_level_capacity_genesis_point_split.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-151d](./specs/MetaVifi/MetaVifi_high_level_depth/MetaVifi_high_level_capacity_genesis_point_split.spec#L78-L102) `utMvTheGenesisPointsCapacityOneRtSold`<br>The genesis point's capacity one RT sold is 38,947.286429 USDC. | <a href="./confs/MetaVifi/MetaVifi_high_level_depth/high_level_capacity_genesis_point_split.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-152](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_watermark.spec#L21-L38) `utMvAPayoutLowersAVenuesWatermarkByAllItConsumed`<br>A payout never takes a venue's unbooked gain out unbooked: its watermark falls by all it consumed. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice_fund_watermark.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> [Issue #37](#issue-audit-37) |
| [MV-UT-152a](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_watermark_fixed.spec#L8-L36) `utMvAPayoutBooksAllAVenueConsumedInItsWatermarkOrThePendingGain`<br>A part pull of only one gaining honest open venue is booked as watermark fall or pending gain. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice_fund_watermark_fixed.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-153](./specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice_silent_read.spec#L8-L25) `utMvASilentVenueCountsAtItsLastTrustedRead`<br>A venue that goes silent counts at the value of its last trusted read. | <a href="./confs/MetaVifi/MetaVifi_venues_ayc/ayc_cap_slice_silent_read_admitted.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Issue #42](#issue-audit-42), acknowledged |
| [MV-UT-155](./specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice_order_watermarks.spec#L8-L23) `utMvARaiseLowersTheSameWatermarksWhateverTheListingOrder`<br>A raise lowers the same watermarks whatever the listing order of two venues. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/MetaVifi/MetaVifi_venues_ayc/ayc_cap_slice_order_watermarks.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> [Issue #32](#issue-audit-32) |
| [MV-UT-155d](./specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice_order_watermarks_trusted.spec#L11-L47) `utMvARaiseOverTwoTrustedVenuesLowersEachWatermarkWithinOneUnitGivenTheShareBound`<br>With both venues read trusted, a raise's watermarks differ by at most one unit between the orders. | <a href="./confs/MetaVifi/MetaVifi_venues_ayc/ayc_cap_slice_order_watermarks_trusted_shares_admitted.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-155e](./specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice_order_watermarks_trusted.spec#L49-L88) `utMvARaiseOverAnEmptyUntrustedAndATrustedVenueLowersEachWatermarkWithinOneUnit`<br>With one venue empty and untrusted on its own read and the other read trusted, a raise's watermarks differ by at most one unit between the orders. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-UT-155f](./specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice_order_watermarks_trusted.spec#L90-L131) `utMvARaiseOverTwoEmptyUntrustedVenuesLowersEachWatermarkWithinOneUnit`<br>With both venues empty and untrusted on their own reads, a raise's watermarks differ by at most one unit between the orders. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-UT-155g](./specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice_order_watermarks_trusted.spec#L133-L161) `utMvARaiseSkipsANonEmptyUntrustedVenueAndLowersTheOtherAlikeInEitherOrder`<br>A raise keeps the watermark of a venue untrusted on its own read and not empty, and leaves the other venue's watermark the same under either order. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-UT-156](./specs/MetaVifi/MetaVifi_math/MetaVifi_unit_tests_rho_sale.spec#L21-L29) `utMvAPoolPriceAnRtSaleMovesToNeverLowersTheLocksRho`<br>A pool price an RT sale moves to never lowers the rho a termination's lock reads. | <a href="./confs/MetaVifi/MetaVifi_math/unit_tests_rho_sale.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Issue #29](#issue-audit-29), acknowledged |
| [MV-UT-157](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_gain_rate.spec#L8-L21) `utMvAMarkBooksAtMostAWeekAtTheTopGainRate`<br>A mark books on a venue at most seven days of gain at 50 % a year on its watermark. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_gain_rate_admitted.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Known issue #319](#issue-319) |
| [MV-UT-158](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_status_silent_window.spec#L27-L38) `utMvAVenueSilentPastItsFreezeWindowCountsBelowItsWatermark`<br>A venue silent past its freeze window counts below its watermark. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_status_silent_window_admitted.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Known issue #318](#issue-318) |
| [MV-UT-159](./specs/MetaVifi/MetaVifi_math/MetaVifi_math_slice_depth_rate_floor.spec#L7-L22) `utMvADepthMintAtOrBelowTheOracleRateLowersTheRateByAtMostRounding`<br>A depth mint at a rate at or below the oracle rate lowers the protocol rate by at most rounding. | <a href="./confs/MetaVifi/MetaVifi_math/math_slice_depth_rate_floor.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-161b](./specs/MetaVifi/MetaVifi_math_exit/MetaVifi_math_slice_exit_dust_cut.spec#L7-L24) `utMvAnAcceptedCutExitFallsShortOfItsBestSizeByAtMostTheRootsRoundingAndOneDollar`<br>An accepted exit cut to whole dollars buys at most 2e18/pR + 2 + 1e12 RT wei below what it affords. | <a href="./confs/MetaVifi/MetaVifi_math_exit/math_slice_exit_dust_cut.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-164](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice_exact_out_bounds.spec#L10-L21) `utMvAnExactOutReverseFillTakesNoMoreFiatThanItsHubCanPayFor`<br>An exact-out reverse fill takes in at most the fiat its hub can pay for at the fill rate. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_exact_out_bounds.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-166](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice_exact_out_bounds.spec#L23-L35) `utMvAnExactOutReverseFillPaysAtMostWhatItsFiatBuys`<br>An exact-out reverse fill pays at most the gross dollars its fiat buys at the fill rate. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_exact_out_bounds.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-167](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice_exact_out_bounds.spec#L37-L59) `utMvAForwardFillSplitsItsFeeBetweenTheVaultAndTheGuarantors`<br>A forward fill gives the vault's fee book its share of the fee and the Guarantors' book the rest. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_exact_out_bounds.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-168](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_gain_step_own.spec#L9-L23) `utMvTheGainStepRaisesOnlyItsVenuesWatermarkByItsGain`<br>A venue's gain step raises its own watermark by exactly the gain it books and no other venue's. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_gain_step_own.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-169](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_mark_parts.spec#L10-L29) `utMvTheMarkKeepsASilentSecondVenuesWatermark`<br>A yield mark keeps the second venue's watermark when that venue fails its value or price-time read. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice_mark_parts.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-170](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_mark_parts.spec#L31-L47) `utMvAMarkClearsATrustedVenuesClock`<br>A yield mark that reads a venue trusted leaves that venue's freeze clock at zero. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice_mark_parts.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-171](./specs/MetaVifi/MetaVifi_high_level_depth/MetaVifi_high_level_deploy_idle_floor.spec#L10-L21) `utMvADepositThatZeroesAWatermarkCostsTheFloatTheDepositAndTheWatermark`<br>A deposit that zeroes a venue's watermark costs the float at least the deposit plus that watermark. | <a href="./confs/MetaVifi/MetaVifi_high_level_depth/high_level_deploy_idle_floor.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-173](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_redemption_loss_step_headroom.spec#L9-L25) `utMvTheLossStepReturnsAShortfallOnlyPastEveryHeadroom`<br>One venue's loss step returns a shortfall only once every live currency's headroom is spent. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_redemption_loss_step_headroom.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-174](./specs/MetaVifi/MetaVifi_math/MetaVifi_unit_tests_release_float.spec#L10-L21) `utMvAReleaseLowersTheReservationByItsAmountAndKeepsTheFloat`<br>A reservation release lowers the reservation by its amount and leaves the float as it was. | <a href="./confs/MetaVifi/MetaVifi_math/unit_tests_release_float.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-179](./specs/MetaVifi/MetaVifi_math/MetaVifi_unit_tests_venue_deposit_friction.spec#L11-L32) `utMvAVenueDepositBooksTheRestAndTheWholeLossAsFriction`<br>A venue deposit books as friction exactly the rest of its amount plus all the value the venue lost. | <a href="./confs/MetaVifi/MetaVifi_math/unit_tests_venue_deposit_friction.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-179a](./specs/MetaVifi/MetaVifi_math/MetaVifi_unit_tests_venue_deposit_friction_first_use.spec#L14-L41) `utMvAVenueDepositBooksTheRestTheWholeLossAndTheFirstUseReserveAsFriction`<br>A venue deposit books as friction the rest of its amount, all the value the venue lost, and on the venue's first deposit the rise of the rounding reserve to the liability less the dust. | <a href="./confs/MetaVifi/MetaVifi_math/unit_tests_venue_deposit_friction_first_use.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-192](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice_forward_door_price.spec#L10-L22) `utMvAForwardFillDeliversAtItsDoorsClearingPrice`<br>A forward fill delivers its net dollars' worth of fiat at its clearing price, rounded down. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_forward_door_price.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-201](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_saved_total.spec#L5-L15) `utMvThetaStepKeepsTheSavedTotalWithinTheWindow`<br>A clock step never takes the saved breach total past the grace window from a total within it. | <a href="./confs/MetaVifi/MetaVifi_termination_theta/theta_clock_slice_saved_total.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-202](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_pull_gain.spec#L17-L41) `utMvAPayoutBooksAllAnOpenVenuePays`<br>A payout books every unit an open venue pays, as the fall of its watermark or as pending gain. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice_pull_gain.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Issue #46](#issue-audit-46), limit of the fix |
| [MV-UT-202a](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_pull_gain.spec#L43-L71) `utMvAPayoutBooksAllAnOpenVenuePaysButTheFriction`<br>A payout from one open venue alone books its pay less friction as watermark fall or pending gain. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice_pull_gain.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-203](./specs/MetaVifi/MetaVifi_math_exit/MetaVifi_math_slice_root_width.spec#L8-L21) `utMvTheExitRootSizesEveryExitOfTheAdmittedWidths`<br>For amounts of real widths and any rate of 128 bits, the exit root refuses only an exit with no real root. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/MetaVifi/MetaVifi_math_exit/math_slice_root_width.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> [Issue #47](#issue-audit-47) |
| [MV-UT-204](./specs/MetaVifi/MetaVifi_math_exit/MetaVifi_math_slice_root_width.spec#L23-L41) `utMvTheExactOutNetIsComputedForEveryTargetOfTheAdmittedWidths`<br>At real widths and a reference rate the gate admits, the exact-output net is computed for every target. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <a href="./confs/MetaVifi/MetaVifi_math_exit/math_slice_root_width_bracket.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> [Issue #55](#issue-audit-55) |
| [MV-UT-205](./specs/MetaVifi/MetaVifi_math_funded_rate/MetaVifi_math_slice_funded_rate_oracle_bound.spec#L7-L18) `utMvAMintFromBelowTheOracleRateIssuesTheRedemptionThatHoldsIt`<br>From at or below the oracle rate, a mint issues the redemption tokens that keep the protocol rate at it. | <a href="./confs/MetaVifi/MetaVifi_math_funded_rate/math_slice_funded_rate_oracle_bound.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-206](./specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice_raise_pro_rata.spec#L31-L60) `utMvARaiseOverTwoTrustedVenuesLowersEachByItsShareWithinOneUnit`<br>With both venues read trusted, a raise lowers each by its share of the loss, within one unit. | <a href="./confs/MetaVifi/MetaVifi_venues_ayc/ayc_cap_slice_raise_pro_rata.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-207](./specs/MetaVifi/MetaVifi_math_funded_rate/MetaVifi_math_slice_funded_rate_subsidy_bound.spec#L7-L18) `utMvAMintFromAboveTheOracleRateIssuesNoMoreRedemptionThanHoldsIt`<br>From above the oracle rate, a mint issues no more redemption tokens than keep the protocol rate at it. | <a href="./confs/MetaVifi/MetaVifi_math_funded_rate/math_slice_funded_rate_subsidy_bound.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-208](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_reverse_clip.spec#L31-L46) `utMvAReverseFillPastTheBandsTopIsCutIntoTheBand`<br>A reverse fill that would leave the desk's effect above the band's top is cut into the band. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_reverse_clip.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-209](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice_fill_ft_per_dollar.spec#L13-L26) `utMvAForwardFillGivesFtPerNetDollarWithinOneBandUnderTheMintPrice`<br>A forward fill gives no more FT per net dollar than the mint price, and at most one band fewer. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_fill_ft_per_dollar.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-210](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice_fill_ft_per_dollar.spec#L28-L39) `utMvAForwardFillGivesNoMoreFtPerNetDollarThanTheExitMark`<br>A forward fill gives no more FT per net dollar than the exit mark, the protocol rate plus rho. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_fill_ft_per_dollar.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-211](./specs/MetaVifi/MetaVifi_yield_and_loss_nav/MetaVifi_nav_slice_exit_value.spec#L65-L77) `utMvTheNavOfOneLiveCurrencyIsItsBooksLessItsExitValue`<br>With one live currency, nav is the float plus its escrow, hub and vault fee book less its exit value, floored at zero. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_nav/nav_slice_exit_value.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-212](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice_doors_shut.spec#L24-L43) `utMvAFillAtADoorWithNoPriceFillsNothing`<br>A fill whose direction has no desk price fills nothing and moves no book. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_shut_fills.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-213](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice_doors_shut.spec#L45-L64) `utMvAFillOnAPendingPrintFillsNothing`<br>While a newer print waits at the gate, none of the four fills fills anything or moves a book. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_shut_fills.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-214](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice_doors_shut.spec#L66-L87) `utMvAFillWithTheLiveStreetPricePastTheBandFillsNothing`<br>A fill whose live street price is off the block's by more than 10 bps fills nothing and moves no book. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_shut_fills.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-215](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice_doors_shut.spec#L89-L108) `utMvAFillWithTheMintPriceOverTheLiveStreetPriceFillsNothing`<br>A fill with the live mint price above the live street price fills nothing and moves no book. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_shut_fills.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-216](./specs/MetaVifi/MetaVifi_swaps/MetaVifi_exit_out_slice_oracle_reads.spec#L44-L59) `utMvAContractionWithTheDeskOffAsksTheRateSourceNothing`<br>With the reverse desk's price unset, a contraction asks the rate source nothing, so no oracle rate, stale or rejected, changes what it pays. | <a href="./confs/MetaVifi/MetaVifi_swaps/exit_out_slice_oracle_reads.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-230](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_capacity_donations.spec#L18-L28) `utMvADonationLeavesACurrencysLiquidCapacity`<br>A token balance moved by a donation leaves a currency's liquid capacity as it was. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_capacity_donations.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-231](./specs/MetaVifi/MetaVifi_math/MetaVifi_varq_delta_slice_price_direction.spec#L51-L62) `utMvSellingRedemptionOnTheVpammNeverRaisesItsPrice`<br>A vpAMM sale of RT moves the pool's price only toward a lower price of RT in FT. | <a href="./confs/MetaVifi/MetaVifi_math/varq_delta_slice_price_direction.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-232](./specs/MetaVifi/MetaVifi_math/MetaVifi_varq_delta_slice_price_direction.spec#L64-L74) `utMvBuyingRedemptionOnTheVpammNeverLowersItsPrice`<br>A vpAMM buy of RT moves the pool's price only toward a higher price of RT in FT. | <a href="./confs/MetaVifi/MetaVifi_math/varq_delta_slice_price_direction.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-233](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_mark_empty_venue.spec#L11-L37) `utMvACoveredMarkClearsTheWatermarkOfAnEmptyVenue`<br>A covered mark clears the watermark of every venue whose principal and value read zero. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice_mark_empty_venue.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-234](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_mark_empty_venue_books.spec#L11-L56) `utMvACoveredMarkOverAnEmptyVenueKeepsTheFloatAndTheBooks`<br>A covered mark with any venue empty keeps the float and every book and lowers no other watermark. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice_mark_empty_venue_books.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-235](./specs/MetaVifi/MetaVifi_yield_and_loss_nav/MetaVifi_nav_slice_mark_identity.spec#L27-L54) `utMvALiveCurrencysMarksAndCirculatingFiatAddUpToItsRedemptionSupply`<br>With all its redemption tokens pooled or parked, the one live currency's marks and circulating fiat, each over the mark's divisor, sum to that supply, within five floors and supply / divisor. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_nav/nav_slice_mark_identity.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-236](./specs/MetaVifi/MetaVifi_swaps/MetaVifi_exit_out_slice_root_cut.spec#L22-L42) `utMvAnExactInExitBuysBackItsRootCutToWholeDollars`<br>An exact-in exit with the desk off buys back at most 1e12 RT wei less than its root, never more. | <a href="./confs/MetaVifi/MetaVifi_swaps/exit_out_slice_root_cut.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-239](./specs/MetaVifi/MetaVifi_swaps/MetaVifi_exit_out_slice_payout_bound.spec#L17-L34) `utMvAContractionPaysAtMostItsFiatOverTheProtocolRate`<br>With the desk off, a contraction pays at most its FT over the protocol rate, within one FT wei. | <a href="./confs/MetaVifi/MetaVifi_swaps/exit_out_slice_payout_bound.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-UT-240](./specs/MetaVifi/MetaVifi_math/MetaVifi_mint_legs_slice_parity_floor.spec#L11-L28) `utMvOnTheMintLegsSliceAMintAtParityNeverEndsBelowTheRate`<br>A mint at parity never leaves the protocol rate below the oracle rate, but for its fiat floor. | <a href="./confs/MetaVifi/MetaVifi_math/mint_legs_slice_parity_floor.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-241](./specs/MetaVifi/MetaVifi_swaps/MetaVifi_exit_out_slice_payout_burn.spec#L17-L33) `utMvAContractionPaysAtMostTheFiatItBurnsOverTheProtocolRate`<br>With the desk off, a contraction pays at most the FT it burns over the protocol rate, plus one wei. | <a href="./confs/MetaVifi/MetaVifi_swaps/exit_out_slice_payout_burn.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-246](./specs/MetaVifi/MetaVifi_math_exit/MetaVifi_exitmath_shift_up_ceil.spec#L9-L15) `utMvShiftUpIsTheShiftedValueRoundedUp`<br>ExitMath's rounded-up shift is value over 2^shift rounded up, at any shift it takes. | <a href="./confs/MetaVifi/MetaVifi_math_exit/exitmath_shift_up_ceil.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-247](./specs/MetaVifi/MetaVifi_venues_silent/MetaVifi_venue_status_reads.spec#L8-L23) `utMvASilentVenueReadsItsWatermarkUnlessItsPrincipalAnswersZero`<br>A silent or stale venue reads its watermark, untrusted, or a trusted zero once its principal answers zero. | <a href="./confs/MetaVifi/MetaVifi_venues_silent/venue_status_reads.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-248](./specs/MetaVifi/MetaVifi_venues_silent/MetaVifi_venue_status_reads.spec#L25-L41) `utMvAFreshVenueReadsTrustedAtItsLiveValuation`<br>A fresh venue reads trusted at its live valuation, a zero-cap one held to its watermark. | <a href="./confs/MetaVifi/MetaVifi_venues_silent/venue_status_reads.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-249](./specs/MetaVifi/MetaVifi_venues_silent/MetaVifi_venue_slice_second_clock.spec#L10-L26) `utMvAMarkClearsATrustedSecondVenuesClock`<br>A yield mark that reads the second venue trusted leaves that venue's freeze clock at zero. | <a href="./confs/MetaVifi/MetaVifi_venues_silent/venue_slice_second_clock.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-UT-259](./specs/MetaVifi/MetaVifi_high_level_float/MetaVifi_high_level_hub_moves_nav.spec#L8-L34) `utMvAHubOrHeadroomMoveLeavesTheBooksNavSums`<br>A hub or headroom move leaves the books nav sums, and the parked books, as they were. | <a href="./confs/MetaVifi/MetaVifi_high_level_float/high_level_hub_moves_nav.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-UT-260](./specs/MetaVifi/MetaVifi_swaps/MetaVifi_exit_out_slice_exact_out_burn.spec#L17-L50) `utMvAnExactOutExitBurnsItsDollarsInRtAndFtAtTheFlooredRate`<br>With the desk off, exact-out exits burn RT per dollar, FT at the floored rate, and park the rest. | <a href="./confs/MetaVifi/MetaVifi_swaps/exit_out_slice_exact_out_burn.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |

#### Reachability

| Properties | Status |
|---|---|
| [MV-RC-02](./specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_reachability.spec#L8-L16) `rcMvTheCoreCanRegisterACurrencyOnTheFreeId`<br>The protocol can register a currency on the free id. | <a href="./confs/MetaVifi/MetaVifi_genesis/currency_genesis_reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-04](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_reachability.spec#L8-L15) `rcMvTheMarkCanLowerTheFloat`<br>A yield mark can write a loss off the float. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_reachability.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-05](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_reachability.spec#L7-L25) `rcMvExpansionBelowOracleRateRaisingHeadroomIsReachable`<br>A minter can expand while the books' rate is under the oracle's and raise headroom. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/reachability.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RC-05c](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_reachability_expansion_desk_off_run.spec#L7-L27) `rcMvAnExactInExpansionBelowOracleRateWithTheDeskOffCanRaiseHeadroom`<br>With the OTC desk off, an exact-in mint while the books' rate is under the oracle's can raise headroom. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/reachability_expansion_desk_off_exact_in.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RC-05d](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_reachability_expansion_desk_off_run.spec#L29-L49) `rcMvAnExactOutExpansionBelowOracleRateWithTheDeskOffCanRaiseHeadroom`<br>With the OTC desk off, an exact-out mint while the books' rate is under the oracle's can raise headroom. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/reachability_expansion_desk_off_exact_out.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RC-09](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_reachability.spec#L17-L25) `rcMvTheMarkCanReturnAShortfall`<br>A yield mark can return a loss larger than the vault's whole claim as a shortfall. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_reachability.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-10](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_reachability.spec#L27-L35) `rcMvTheMarkCanBookAGain`<br>A yield mark can book a venue's gain to the live currencies. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_reachability.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-11](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice.spec#L57-L76) `rcMvFundCanDrawOnTheSecondVenueAfterTheFirstRefusesToPay`<br>A payout can be funded by the second venue after the first answers its value and refuses to pay. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-12](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice.spec#L78-L95) `rcMvFundCanDrawOnTheSecondVenueAfterTheFirstIsSilent`<br>A payout can be funded by the second venue after the first refuses its value read. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-13](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice.spec#L97-L114) `rcMvTheMarkCanBookOneVenueWhileAnotherIsSilent`<br>A yield mark can book one listed venue while another refuses its value read. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-15](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_properties.spec#L55-L71) `rcMvRemoveDepthCanPullFromThePool`<br>A depth removal can pull redemption tokens from the pool past what the parked books cover. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-16](./specs/MetaVifi/MetaVifi_termination/MetaVifi_mark_termination_escalation.spec#L11-L19) `rcMvAMarkWithAShortfallCanEscalateIntoTheRaise`<br>A yield mark that finds a loss its ledgers cannot absorb can escalate into the raise. | <a href="./confs/MetaVifi/MetaVifi_termination/mark_termination_escalation.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-21](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_reachability.spec#L27-L37) `rcMvClaimFiatPaysWhilePaused`<br>A terminated currency's fiat claim can still pay out during a protocol or currency pause. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-30](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level.spec#L100-L120) `rcMvDepthAdditionPassesTheOracleRateByMoreThanRounding`<br>A depth addition over the RT supply can carry the books' rate past the oracle's beyond rounding. | <a href="./confs/MetaVifi/MetaVifi_high_level/high_level.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RC-32](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_reachability.spec#L39-L54) `rcMvConvertExcessHeadroomRunsWhilePaused`<br>Converting excess headroom can still lower it during a pause of the protocol or of the currency. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/reachability_convert_excess_headroom_paused.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-35](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec#L274-L285) `rcMvSweepCanRaiseATerminatedCurrencysParkedFiat`<br>A keeper's sweep of a currency terminated before the call can raise its parked fiat. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_parked_fiat_sweep_reach.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-39](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice.spec#L38-L54) `rcMvAStepIntoAStretchBelowCanCarryBreachTime`<br>A step into a stretch below the floor, after some time above it, can carry a saved breach time. | <a href="./confs/MetaVifi/MetaVifi_termination_theta/theta_clock_slice_stretch_reach.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-42](./specs/MetaVifi/MetaVifi_termination/MetaVifi_mark_termination_reachability_yield_paused.spec#L8-L18) `rcMvMarkYieldRunsWhilePaused`<br>A yield mark can complete while the protocol and its currency are both paused. | <a href="./confs/MetaVifi/MetaVifi_termination/mark_termination_reachability_yield_paused.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RC-43](./specs/MetaVifi/MetaVifi_termination/MetaVifi_mark_termination_reachability_loss_paused.spec#L8-L18) `rcMvRealizeForLossRunsWhilePaused`<br>A loss realization can complete while the protocol and its currency are both paused. | <a href="./confs/MetaVifi/MetaVifi_termination/mark_termination_reachability_loss_paused.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RC-45](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_reachability_fiat_claim_last.spec#L8-L17) `rcMvAFiatClaimCanTakeTheWholeEscrowLeft`<br>A fiat claim can take the whole escrow a terminated currency has left. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/reachability_fiat_claim_last.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-46](./specs/MetaVifi/MetaVifi_high_level_vault/MetaVifi_high_level_curator_defend_uncapped.spec#L8-L19) `rcMvACuratorsDefendCanPassTheAllocatorsCap`<br>A Curator's defend can move more than the Allocator's cap for its window. | <a href="./confs/MetaVifi/MetaVifi_high_level_vault/high_level_curator_defend_uncapped.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-47](./specs/MetaVifi/MetaVifi_yield_and_loss_nav/MetaVifi_nav_slice_live_part.spec#L75-L83) `rcMvNavCanReadALiveCurrencyAtANonzeroPrice`<br>Nav can read a live currency with redemption tokens in issue at a nonzero pool price. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss_nav/nav_slice_live_part.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-48](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_asks.spec#L28-L42) `rcMvAPayoutCanDrawOnAVenueThatReportsNothingPayable`<br>A payout can ask and be paid by a venue that reports nothing payable. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice_fund_asks.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-49](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_reachability_convert_any_caller.spec#L7-L23) `rcMvAnyCallerCanConvertExcessOverANonzeroCap`<br>A caller with no role can convert a currency's excess over a cap of one USDC unit or more. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/reachability_convert_nonzero_cap.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-51](./specs/MetaVifi/MetaVifi_termination/MetaVifi_mark_termination_enforce_close_report_reach.spec#L8-L17) `rcMvAnEnforcedTerminationCanReturnOnTheCloseReport`<br>An enforced termination can return with the theta clock's close report. | <a href="./confs/MetaVifi/MetaVifi_termination/mark_termination_enforce_close_report_reach.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-52](./specs/MetaVifi/MetaVifi_termination/MetaVifi_mark_termination_enforce_close_report_reach.spec#L19-L28) `rcMvAnEnforcedTerminationCanReturnOnAnotherReport`<br>An enforced termination can return with an outcome other than the theta clock's close report. | <a href="./confs/MetaVifi/MetaVifi_termination/mark_termination_enforce_close_report_reach.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-60](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_reachability_binders_first_set.spec#L10-L18) `rcMvTheFirstVaultBindingReturnsOnAnUnwiredCore`<br>On an unwired core, governance's first vault binding can return and bind the vault. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/reachability_binders_first_set.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-61](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_reachability_binders_first_set.spec#L20-L29) `rcMvTheFirstFactoryBindingReturnsOnAnUnwiredCore`<br>On an unwired core, governance's first factory binding can return and bind the factory. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/reachability_binders_first_set.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-62](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_reachability_binders_first_set.spec#L31-L39) `rcMvTheFirstKeeperBindingReturnsOnAnUnwiredCore`<br>On an unwired core, governance's first keeper binding can return and bind the keeper. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/reachability_binders_first_set.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-63](./specs/MetaVifi/MetaVifi_high_level_depth/MetaVifi_high_level_depth_addition_drained_pool.spec#L29-L40) `rcMvADepthAdditionReturnsAtTheDrainedPoint`<br>At the drained point, a depth addition of hub dollars returns. | <a href="./confs/MetaVifi/MetaVifi_high_level_depth/high_level_depth_addition_drained_pool.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RC-63b](./specs/MetaVifi/MetaVifi_high_level_depth/MetaVifi_high_level_depth_addition_drained_pool_two_units_free_nav.spec#L34-L46) `rcMvATwoUnitDepthAdditionReturnsAtTheDrainedPointWithTheNavFree`<br>At the drained point, a depth addition of two raw USDC units from the hub can return, NAV free. | <a href="./confs/MetaVifi/MetaVifi_high_level_depth/high_level_depth_addition_drained_pool_two_units_free_nav.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-67](./specs/MetaVifi/MetaVifi_reverts_redeemers_refused/MetaVifi_reverts_payouts_while_redeemers_refused.spec#L40-L52) `rcMvCollectManagerFeeCanPayWhileTheVaultRefusesItsRedeemers`<br>CollectManagerFee can pay while the vault's liquidity report reads backing below its reservation. | <a href="./confs/MetaVifi/MetaVifi_reverts_redeemers_refused/reverts_payouts_while_redeemers_refused.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-67a](./specs/MetaVifi/MetaVifi_reverts_redeemers_refused/MetaVifi_reverts_fee_call_while_redeemers_refused_reach.spec#L10-L23) `rcMvAManagerFeeCallCanStartWhileTheVaultRefusesItsRedeemers`<br>A manager-fee call can start while the liquidity report reads backing below its reservation. | <a href="./confs/MetaVifi/MetaVifi_reverts_redeemers_refused/reverts_fee_call_while_redeemers_refused_reach.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-68](./specs/MetaVifi/MetaVifi_reverts_redeemers_refused/MetaVifi_reverts_payouts_while_redeemers_refused.spec#L54-L66) `rcMvClaimFiatCanPayWhileTheVaultRefusesItsRedeemers`<br>ClaimFiat can pay while the vault's liquidity report reads backing below its reservation. | <a href="./confs/MetaVifi/MetaVifi_reverts_redeemers_refused/reverts_payouts_while_redeemers_refused_fund_exact_top_up.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-69a](./specs/MetaVifi/MetaVifi_high_level_depth/MetaVifi_high_level_capacity_genesis_point.spec#L33-L58) `rcMvALowerPoolPriceCanLowerTheCapacityAtTheGenesisPoint`<br>At the genesis point a lower pool price can lower a live currency's capacity past one unit. | <a href="./confs/MetaVifi/MetaVifi_high_level_depth/high_level_capacity_genesis_point_bracket.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-70](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_watermark.spec#L40-L57) `rcMvAPayoutCanTakeAVenuesUnbookedGainOutUnbooked`<br>A payout can take a venue's unbooked gain out unbooked, its principal left. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice_fund_watermark.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-70a](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_watermark_fixed.spec#L40-L67) `rcMvAPayoutCanTakeAClosedVenuesGainOutUnbookedOnTheFix`<br>A payout can take a closed venue's unbooked gain out unbooked, its principal left. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice_fund_watermark_fixed.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-71](./specs/MetaVifi/MetaVifi_venues_payable/MetaVifi_venue_slice_payable_fund.spec#L46-L57) `rcMvAPayoutCanRefuseWhileTheVenuesCanPayIt`<br>A payout can refuse while the venues together can pay it. | <a href="./confs/MetaVifi/MetaVifi_venues_payable/venue_slice_payable_fund.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-72](./specs/MetaVifi/MetaVifi_reverts_redeemers_refused/MetaVifi_reverts_rent_while_redeemers_refused.spec#L24-L36) `rcMvClaimRentCanPayWhileTheVaultRefusesItsRedeemers`<br>ClaimRent can pay while the vault's liquidity report reads backing below its reservation. | <a href="./confs/MetaVifi/MetaVifi_reverts_redeemers_refused/reverts_rent_while_redeemers_refused_fund_exact_top_up.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-73](./specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice_silent_read.spec#L27-L44) `rcMvASilentVenueCanCountAtOtherThanItsLastTrustedRead`<br>A venue that goes silent can count at other than its last trusted read. | <a href="./confs/MetaVifi/MetaVifi_venues_ayc/ayc_cap_slice_silent_read.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-76](./specs/MetaVifi/MetaVifi_swaps/MetaVifi_exit_out_slice_excess.spec#L53-L70) `rcMvAContractionCanRaiseTheConvertibleExcess`<br>A contraction can raise a currency's convertible excess beyond the exit's rounding. | <a href="./confs/MetaVifi/MetaVifi_swaps/exit_out_slice_excess.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-77](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_hub_push_defend.spec#L25-L34) `rcMvAHubPushCanRaiseTheAllocatorsDefendAllowance`<br>A hub push can raise the Allocator's remaining defend allowance in its window. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-RC-79](./specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice_order_watermarks.spec#L25-L40) `rcMvARaiseCanLowerDifferentWatermarksForTwoListingOrders`<br>A raise can lower different watermarks for two listing orders of the same venues. | <a href="./confs/MetaVifi/MetaVifi_venues_ayc/ayc_cap_slice_order_watermarks.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-79a](./specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice_order_watermarks_trusted.spec#L163-L187) `rcMvARaiseCanLowerDifferentWatermarksForTwoOrdersThroughAnEmptyVenue`<br>A raise can lower different watermarks for two listing orders through an empty venue's read. | <a href="./confs/MetaVifi/MetaVifi_venues_ayc/ayc_cap_slice_order_watermarks_trusted.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-80](./specs/MetaVifi/MetaVifi_math/MetaVifi_unit_tests_rho_sale.spec#L33-L41) `rcMvAPoolPriceAnRtSaleMovesToCanLowerTheLocksRho`<br>A pool price an RT sale moves to can lower the rho a termination's lock reads. | <a href="./confs/MetaVifi/MetaVifi_math/unit_tests_rho_sale.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-81](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_round_trip_full_point.spec#L58-L71) `rcMvAConversionInARoundTripCanExceedThePriorExcess`<br>A conversion between a contraction and an expansion of its dollars can exceed the prior excess. | <a href="./confs/MetaVifi/MetaVifi_high_level/high_level_round_trip_full_point.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-81a](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_round_trip_full_point_two_doors.spec#L25-L41) `rcMvAConversionAfterAContractionCanExceedThePriorExcess`<br>A conversion right after a contraction of one FT can exceed the prior excess. | <a href="./confs/MetaVifi/MetaVifi_high_level/high_level_round_trip_full_point_two_doors.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-82](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_status_short_return.spec#L45-L56) `rcMvAShortValueReturnCanRevertStatus`<br>A venue whose value read returns under 32 bytes can make status revert. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_status_short_return.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-83](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_gain_rate.spec#L23-L35) `rcMvAMarkCanBookMoreThanAWeekAtTheTopGainRate`<br>A mark can book on a venue more than seven days of gain at 50 % a year on its watermark. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_gain_rate.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-84](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_status_silent_window.spec#L42-L53) `rcMvAVenueSilentPastItsFreezeWindowCanCountAtItsWholeWatermark`<br>A venue silent past its freeze window can count at its whole watermark. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_status_silent_window.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-86](./specs/MetaVifi/MetaVifi_raise/MetaVifi_capacity_draw_reach.spec#L21-L31) `rcMvAVaultDrawOfTheWholeCeilingCanGoThrough`<br>The vault can draw the whole announced ceiling while the core's idle USDC covers it. | <a href="./confs/MetaVifi/MetaVifi_raise/capacity_draw_reach.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-88](./specs/MetaVifi/MetaVifi_high_level_vault/MetaVifi_high_level_vault_liquidity_backing.spec#L29-L40) `rcMvTheLiquidityReportCanReadBackingBelowTheHeldReservation`<br>The liquidity report can read backing below the reservation the float holds. | <a href="./confs/MetaVifi/MetaVifi_high_level_vault/high_level_vault_liquidity_backing.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-91b](./specs/MetaVifi/MetaVifi_math_exit/MetaVifi_math_slice_exit_dust_cut.spec#L28-L43) `rcMvAnAcceptedCutExitAtAHeldRateCanParkMoreThanOneMoreRtWeisCost`<br>An exit cut to whole dollars at a held rate can park more than the FT one more RT wei costs. | <a href="./confs/MetaVifi/MetaVifi_math_exit/math_slice_exit_dust_cut.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-110](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_capacity_delivery.spec#L32-L48) `rcMvAWholeCapacityRemovalCanRaiseExactlyThatCapacityForItsHub`<br>A removal of a currency's whole liquid capacity can raise exactly that capacity for its hub. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_capacity_removal_delivery.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-113e](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_gate_from_last_step.spec#L36-L57) `rcMvADipAndALiftCanRecoverTheClockOneGraceWindowPastTheLiftWithNoTerminationDue`<br>After a dip and a lift, a clock can be back above its floor a window past the lift, none ever due. | <a href="./confs/MetaVifi/MetaVifi_termination_theta/theta_clock_slice_gate_from_last_step.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-212](./specs/MetaVifi/MetaVifi_otc_band/MetaVifi_otc_slice_band_reaches.spec#L13-L35) `rcMvAForwardFillCanBeClippedByTheBand`<br>A forward desk fill can be clipped by the band, stopping at its top with part of the ask unfilled. | <a href="./confs/MetaVifi/MetaVifi_otc_band/otc_slice_band_reaches.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RC-213](./specs/MetaVifi/MetaVifi_otc_band/MetaVifi_otc_slice_band_root.spec#L13-L25) `rcMvAFillCanReadAnExitOnWhichTheRootReverts`<br>A forward fill that fills can first read an exit on which ExitMath's root reverts. | <a href="./confs/MetaVifi/MetaVifi_otc_band/otc_slice_band_root.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RC-214](./specs/MetaVifi/MetaVifi_otc_band/MetaVifi_otc_slice_band_nav_after.spec#L13-L33) `rcMvAFillWithinTheBandItReadCanSitPastTheBandAfterIt`<br>A forward fill can stay within 5 bps of the nav it read and pass 5 bps of the nav after it. | <a href="./confs/MetaVifi/MetaVifi_otc_band/otc_slice_band_nav_after.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RC-216](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice_door_mint.spec#L13-L23) `rcMvAForwardFillCanClearUnderTheMintPrice`<br>With one listed currency, a forward fill can clear under the mint price, at the block's price. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_door_mint.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RC-217](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_gain_no_live_reserve.spec#L35-L55) `rcMvAMarkWithNoLiveCurrencyCanReadAGainPastTheReserve`<br>With no live currency, a mark can leave unbooked a gain the backing covers past a nonzero reserve. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_gain_no_live_reserve.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-218](./specs/MetaVifi/MetaVifi_otc_round_trip/MetaVifi_otc_slice_round_trip_print.spec#L29-L47) `rcMvAnOtcRoundTripAcrossAPrintCanSellBackAllItsFt`<br>A round trip across one print in the same block can sell back all the FT it bought. | <a href="./confs/MetaVifi/MetaVifi_otc_round_trip/otc_slice_round_trip_print_reach.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RC-219](./specs/MetaVifi/MetaVifi_math_exit/MetaVifi_exitmath_root_agreement.spec#L10-L18) `rcMvTheRevertingExitRootCanRefuseBelowTheBound`<br>Below the overflow bound, the reverting exit root can refuse an input. | <a href="./confs/MetaVifi/MetaVifi_math_exit/exitmath_root_agreement.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-220](./specs/MetaVifi/MetaVifi_math_exit/MetaVifi_exitmath_root_agreement.spec#L20-L25) `rcMvTheRevertingExitRootCanSizeAnExitBelowTheBound`<br>Below the overflow bound, the reverting exit root can size an exit above zero. | <a href="./confs/MetaVifi/MetaVifi_math_exit/exitmath_root_agreement.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-221](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_gain_no_live.spec#L32-L52) `rcMvAMarkWithNoLiveCurrencyCanBookNoneOfABackedGain`<br>With no live currency, a mark can book none of a gain its one venue reads and the backing covers. | <a href="./confs/MetaVifi/MetaVifi_yield_and_loss/waterfall_slice_gain_no_live.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-222](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_watermark_fixed_open_reach.spec#L10-L38) `rcMvAPayoutCanBookAnOpenVenuesPullWithPartInThePendingGain`<br>A payout can book all it takes from an open venue, part of it in the pending gain. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_slice_fund_watermark_fixed_open_reach.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-224](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_capacity_delivery_split_run.spec#L51-L68) `rcMvAWholeCapacityRemovalWithFtFirstCanRaiseExactlyThatCapacityForItsHub`<br>With FT first in the vpAMM, a whole capacity removal can raise exactly that capacity for its hub. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_capacity_delivery_split.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-225](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_capacity_delivery_split_run.spec#L70-L87) `rcMvAWholeCapacityRemovalWithFtSecondCanRaiseExactlyThatCapacityForItsHub`<br>With FT second in the vpAMM, a whole capacity removal can raise exactly that capacity for its hub. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_capacity_delivery_split.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-226](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_delist_written_down.spec#L10-L27) `rcMvAVenueWrittenDownToZeroWithItsBasisCanBeDelisted`<br>A venue that answers zero value, its watermark written down to zero and its basis kept, can be delisted. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_delist_written_down.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-227](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_delist_written_down.spec#L29-L44) `rcMvAVenueWrittenDownToZeroWithNoBasisCanBeDelisted`<br>A venue that answers zero value, with a zero watermark and no basis, can be delisted. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-RC-230](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_reverse_clip.spec#L50-L60) `rcMvAReverseFillPastTheBandsTopCanBeCutAboveZero`<br>A reverse fill past the band's top can be cut to a fill above zero. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_reverse_clip.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-231](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_relist_retired.spec#L53-L65) `rcMvAVenueDelistedWithAPrincipalIsRefusedAListing`<br>A venue that reports a principal can be delisted, and the listing after it is refused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_relist_retired_admitted.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-232](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_relist_retired.spec#L39-L51) `rcMvAVenueDelistedWithoutAPrincipalCanBeListedAgain`<br>A venue delisted without a principal can be listed again. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_relist_retired_admitted.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-233](./specs/MetaVifi/MetaVifi_high_level_vault/MetaVifi_high_level_custody_exact_ask.spec#L60-L82) `rcMvAnExactlyPaidPayoutCanPullAVenueWithNoWriteOff`<br>An exactly paid payout can pull a venue and write off no watermark. | <a href="./confs/MetaVifi/MetaVifi_high_level_vault/high_level_custody_exact_ask_claim_fiat.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-234](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_pull_gain.spec#L75-L101) `rcMvAPullThatEmptiesAVenueBooksNoneOfTheYieldLeftInIt`<br>A pull that empties an open venue books what it paid and none of the yield left in it. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-RC-234a](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_pull_gain.spec#L103-L123) `rcMvAPayoutCanEmptyAnOpenVenueWithOnePull`<br>A payout can empty an open venue with one pull that pays the venue's whole value. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-RC-235](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_otc_zero_fee.spec#L26-L37) `rcMvSetOtcPricesCanStoreAForwardPriceAtAFeeAboveZero`<br>At a fee above zero, the setter can store a nonzero forward price. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_otc_zero_fee.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-236](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_binders_once_set.spec#L48-L60) `rcMvASecondVaultBindingIsCalledAfterTheFirstReturns`<br>On an unwired core, a first vault binding returns, and a second binding call follows it. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_binders_once_set.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-237](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_binders_once_set.spec#L62-L74) `rcMvASecondFactoryBindingIsCalledAfterTheFirstReturns`<br>On an unwired core, a first factory binding returns, and a second binding call follows it. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_binders_once_set.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-238](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_binders_once_set.spec#L76-L88) `rcMvASecondKeeperBindingIsCalledAfterTheFirstReturns`<br>On an unwired core, a first keeper binding returns, and a second binding call follows it. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_binders_once_set.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-240](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice_doors_shut.spec#L112-L123) `rcMvAFillCanMeetTheLiveStreetPricePastTheBand`<br>A fill can meet a live street price off the block's by more than 10 bps. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_shut_fills.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-241](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_deposit_floor.spec#L29-L41) `rcMvAGuarantorDepositWithAShareFloorCanGoThrough`<br>A Guarantor deposit with a nonzero share floor can go through. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_deposit_floor.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-242](./specs/MetaVifi/MetaVifi_swaps/MetaVifi_exit_out_slice_oracle_reads.spec#L63-L75) `rcMvAContractionWithTheDeskOffCanGoThrough`<br>With the reverse desk's price unset, a contraction can go through. | <a href="./confs/MetaVifi/MetaVifi_swaps/exit_out_slice_oracle_reads.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-243](./specs/MetaVifi/MetaVifi_math_exit/MetaVifi_math_slice_exit_dust_cut_real_rate.spec#L7-L29) `rcMvACutExitAtARealRateCanParkWhatAMillionMoreRtWeiCost`<br>At a real rate an accepted exit of at least one dollar can park over a million times what one more RT wei costs. | <a href="./confs/MetaVifi/MetaVifi_math_exit/math_slice_exit_dust_cut_real_rate.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-246](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_capacity_delivery_split_liquidity_bound.spec#L68-L87) `rcMvAWholeCapacityRemovalWithFtFirstAtABoundedLiquidityCanRaiseExactlyThatCapacity`<br>With FT first and the liquidity under 2^96, a whole capacity removal can raise exactly that capacity for its hub. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_capacity_delivery_split_liquidity_bound.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-247](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_capacity_delivery_split_liquidity_bound.spec#L89-L108) `rcMvAWholeCapacityRemovalWithFtSecondAtABoundedLiquidityCanRaiseExactlyThatCapacity`<br>With FT second and the liquidity under 2^96, a whole capacity removal can raise exactly that capacity for its hub. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_capacity_delivery_split_liquidity_bound.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RC-248](./specs/MetaVifi/MetaVifi_high_level_float/MetaVifi_high_level_float_draw_dust.spec#L23-L35) `rcMvADrawCanPassTheFloatByTheDustOfALoss`<br>A draw past the float the loss leaves can return, when that loss is at most the dust. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-RC-250](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_oracle_reads.spec#L26-L34) `rcMvAnExpansionCanAskTheOracle`<br>An expansion can ask the oracle whether its rate is stale, so the count is not blind to reads. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_oracle_reads_expansion_witness.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RC-252](./specs/MetaVifi/MetaVifi_currency_pair_termination/MetaVifi_currency_pair_mark_termination_doors_reach.spec#L22-L32) `rcMvEachTerminationDoorReturnsFromTheRegisteredPairState`<br>From the registered pair state, each mark and termination external function can return. | <a href="./confs/MetaVifi/MetaVifi_currency_pair_termination/currency_pair_mark_termination_doors_reach.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-253](./specs/MetaVifi/MetaVifi_termination_valid_state/MetaVifi_mark_termination_doors_reach.spec#L16-L26) `rcMvEachMarkTerminationDoorReturnsFromTheRegisteredState`<br>From the registered state, each mark and termination external function can return. | <a href="./confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_doors_reach.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-254](./specs/MetaVifi/MetaVifi_termination/MetaVifi_mark_termination_declaration_reach.spec#L10-L18) `rcMvADeclaredTerminationReturnsFromTheRegisteredState`<br>From the registered state, a declared termination can return. | <a href="./confs/MetaVifi/MetaVifi_termination/mark_termination_declaration_reach.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-265](./specs/MetaVifi/MetaVifi_otc/MetaVifi_otc_slice_forward_door_price.spec#L26-L39) `rcMvAForwardFillCanDeliverAFractionOfAUnitRoundedDown`<br>A forward fill can fill where its net dollars buy part of a unit of fiat, which the floor drops. | <a href="./confs/MetaVifi/MetaVifi_otc/otc_slice_forward_door_price.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RC-268](./specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_expansion_headroom_at_or_above.spec#L29-L44) `rcMvAnExpansionAtOrAboveTheOracleRateCanComplete`<br>From a valid state with the books' rate at or above the oracle's, an expansion can complete. | <a href="./confs/MetaVifi/MetaVifi_high_level_expansion/high_level_expansion_headroom_at_or_above.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RC-269](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_oracle_reads_mint.spec#L29-L42) `rcMvAnExpansionAtAStaleOracleCanFundAboveOne`<br>With the desk off, an expansion can complete at a stale oracle with a funding rate above one. | <a href="./confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_oracle_reads_mint.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |

#### Reverts

| Properties | Status |
|---|---|
| [MV-RV-01](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L7-L18) `rvMvVaultLiquidityRefusesInsideACoreDoor`<br>The protocol's liquidity report to the vault cannot be read while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-02](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice.spec#L118-L143) `rvMvFundSkipsAVenueThatRefusesToPay`<br>A payout skips a venue whose value read or withdrawal fails and draws on the next one that can pay. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-RV-04](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_properties.spec#L75-L85) `rvMvRemoveDepthRefusesAPullAboveTheResidualDepth`<br>A depth removal refuses a pull from the pool above the residual depth. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-05](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L20-L31) `rvMvPutFloatRefusesInsideACoreDoor`<br>The vault cannot add to the protocol's float while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-06](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L33-L45) `rvMvPauseRefusesACallerTheGovernanceDoesNotAllow`<br>★ A pause is refused for a caller the governance does not allow at once. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-07](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L47-L59) `rvMvCosignTerminationRefusesACallerTheGovernanceDoesNotAllow`<br>A termination co-sign is refused for a caller the governance does not allow at once. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-08](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L61-L73) `rvMvListAdapterRefusesACallerTheGovernanceDoesNotAllow`<br>A venue listing is refused for a caller the governance does not allow at once. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-09](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L75-L89) `rvMvStepAdapterCapRefusesACallerTheGovernanceDoesNotAllow`<br>A venue cap step is refused for a caller the governance does not allow at once. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-10](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L91-L103) `rvMvDelistAdapterRefusesACallerTheGovernanceDoesNotAllow`<br>A venue delisting is refused for a caller the governance does not allow at once. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-11](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L105-L117) `rvMvSetOtcPremiumLimitRefusesACallerTheGovernanceDoesNotAllow`<br>An OTC premium limit change is refused for a caller the governance does not allow at once. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-12](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L119-L131) `rvMvSetOtcFloorsRefusesACallerTheGovernanceDoesNotAllow`<br>An OTC floors change is refused for a caller the governance does not allow at once. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-13](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L133-L145) `rvMvPushToHubRefusesACallerTheGovernanceDoesNotAllow`<br>A push of float to a hub is refused for a caller the governance does not allow at once. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-14](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L147-L159) `rvMvPullFromHubRefusesACallerTheGovernanceDoesNotAllow`<br>A pull from a hub is refused for a caller the governance does not allow at once. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-15](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L161-L173) `rvMvDeployIdleRefusesACallerTheGovernanceDoesNotAllow`<br>A deployment to a venue is refused for a caller the governance does not allow at once. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-16](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L175-L187) `rvMvCollectManagerFeeRefusesACallerTheGovernanceDoesNotAllow`<br>A manager fee collection is refused for a caller the governance does not allow at once. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-17](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L189-L202) `rvMvDeployHubToHeadroomRefusesACallerNeitherCuratorNorAllowed`<br>A defend from the hub is refused for a caller neither a Curator nor allowed at once. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-18](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L204-L216) `rvMvSyncThetaRefusesACallerOtherThanTheHook`<br>A theta sync is refused for any caller but the currency's stable pool hook. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-19](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L218-L230) `rvMvDrawFloatRefusesACallerOtherThanTheVault`<br>A draw on the float is refused for any caller but the vault. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-20](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L232-L244) `rvMvPutFloatRefusesACallerOtherThanTheVault`<br>A deposit into the float is refused for any caller but the vault. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-21](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L246-L258) `rvMvAccrueManagerFeeRefusesACallerOtherThanTheVault`<br>A manager fee accrual is refused for any caller but the vault. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-22](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L260-L272) `rvMvReserveFloatRefusesACallerOtherThanTheVault`<br>A float reservation is refused for any caller but the vault. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-23](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L274-L286) `rvMvReleaseFloatRefusesACallerOtherThanTheVault`<br>A reservation release is refused for any caller but the vault. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-24](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L288-L300) `rvMvAddDepthRefusesACallerOtherThanTheKeeper`<br>A depth addition is refused for any caller but the keeper. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-25](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L302-L314) `rvMvRemoveDepthRefusesACallerOtherThanTheKeeper`<br>A depth removal is refused for any caller but the keeper. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-26](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L316-L330) `rvMvAddLiquidityRefusesACallerOtherThanTheKeeper`<br>A Guarantor deposit is refused for any caller but the keeper. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-27](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L332-L344) `rvMvRequestRemoveLiquidityRefusesACallerOtherThanTheKeeper`<br>A Guarantor withdrawal request is refused for any caller but the keeper. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-28](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L346-L360) `rvMvRemoveLiquidityRefusesACallerOtherThanTheKeeper`<br>A Guarantor withdrawal payout is refused for any caller but the keeper. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-29](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L362-L374) `rvMvClaimBookRefusesACallerOtherThanTheKeeper`<br>A Guarantor book claim is refused for any caller but the keeper. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-30](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L376-L388) `rvMvSweepssAMMRefusesACallerOtherThanTheKeeper`<br>A stable pool sweep is refused for any caller but the keeper. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-31](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L390-L402) `rvMvPushToHubRefusesWhilePaused`<br>A push of float to a hub is refused while the protocol or that currency is paused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-32](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L404-L416) `rvMvPullFromHubRefusesWhilePaused`<br>A pull from a hub is refused while the protocol or that currency is paused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-33](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L418-L430) `rvMvDeployHubToHeadroomRefusesWhilePaused`<br>A defend from the hub is refused while the protocol or that currency is paused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-34](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L432-L444) `rvMvClaimRentRefusesWhilePaused`<br>A rent claim is refused while the protocol or that currency is paused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-35](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L446-L458) `rvMvAddDepthRefusesWhilePaused`<br>A depth addition is refused while the protocol or that currency is paused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-36](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L460-L472) `rvMvRemoveDepthRefusesWhilePaused`<br>A depth removal is refused while the protocol or that currency is paused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-37](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L474-L486) `rvMvExpansionRefusesWhilePaused`<br>An expansion is refused while the protocol or that currency is paused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RV-39](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L488-L500) `rvMvPutFloatRefusesWhileTheProtocolIsPaused`<br>A deposit into the float is refused while the protocol is paused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-40](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L502-L514) `rvMvDrawFloatRefusesWhileTheProtocolIsPaused`<br>A draw on the float is refused while the protocol is paused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-41](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L516-L528) `rvMvCollectManagerFeeRefusesWhileTheProtocolIsPaused`<br>A manager fee collection is refused while the protocol is paused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-42](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L530-L542) `rvMvDeployIdleRefusesWhileTheProtocolIsPaused`<br>A deployment to a venue is refused while the protocol is paused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-43](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L544-L556) `rvMvExpansionRefusesATerminatedCurrency`<br>An expansion is refused for a terminated currency. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RV-45](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L558-L570) `rvMvPushToHubRefusesATerminatedCurrency`<br>A push of float to a hub is refused for a terminated currency. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-46](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L572-L584) `rvMvPullFromHubRefusesATerminatedCurrency`<br>A pull from a hub is refused for a terminated currency. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-47](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L586-L598) `rvMvAddDepthRefusesATerminatedCurrency`<br>A depth addition is refused for a terminated currency. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-48](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L600-L612) `rvMvRemoveDepthRefusesATerminatedCurrency`<br>A depth removal is refused for a terminated currency. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-49](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L614-L626) `rvMvDeployHubToHeadroomRefusesATerminatedCurrency`<br>A defend from the hub is refused for a terminated currency. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-50](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L628-L640) `rvMvConvertExcessHeadroomRefusesATerminatedCurrency`<br>An excess headroom conversion is refused for a terminated currency. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-51](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_mark_termination.spec#L7-L19) `rvMvMarkYieldRefusesACallerOtherThanTheKeeper`<br>A yield mark is refused for any caller but the keeper. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_mark_termination.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-52](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_mark_termination.spec#L21-L33) `rvMvRealizeForLossRefusesACallerOtherThanTheKeeper`<br>A loss realization is refused for any caller but the keeper. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_mark_termination.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-53](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_mark_termination.spec#L35-L47) `rvMvDeclareTerminationRefusesACallerOtherThanTheKeeper`<br>A declared termination is refused for any caller but the keeper. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_mark_termination.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-54](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_mark_termination.spec#L49-L61) `rvMvEnforceTerminationRefusesACallerOtherThanTheKeeper`<br>An enforced termination is refused for any caller but the keeper. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_mark_termination.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-55](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_mark_termination.spec#L63-L75) `rvMvEnforceTerminationRefusesWhilePaused`<br>An enforced termination is refused while the protocol or that currency is paused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_mark_termination_enforce_paused.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-56](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_mark_termination.spec#L77-L89) `rvMvDeclareTerminationRefusesATerminatedCurrency`<br>A declared termination is refused for a currency already terminated. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_mark_termination.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-57](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_mark_termination.spec#L91-L103) `rvMvEnforceTerminationRefusesATerminatedCurrency`<br>An enforced termination is refused for a currency already terminated. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_mark_termination.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-58](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L642-L654) `rvMvSetOtcPremiumLimitRefusesATerminatedCurrency`<br>A desk premium limit is refused for a terminated currency. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-59](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L656-L668) `rvMvSetOtcFloorsRefusesATerminatedCurrency`<br>Desk floors are refused for a terminated currency. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-60](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L670-L682) `rvMvClaimFiatRefusesALiveCurrency`<br>A fiat claim is refused while the currency is live. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-61](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L684-L696) `rvMvExpansionRefusesOutsideALock`<br>An expansion is refused outside an open PoolManager lock. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RV-62](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_contraction_outside_lock.spec#L8-L21) `rvMvContractionRefusesOutsideALock`<br>A contraction is refused outside an open PoolManager lock. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MV-RV-63](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L698-L710) `rvMvPauseRefusesADurationAboveTheMax`<br>A pause longer than the deployment's maximum is refused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-64](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L712-L722) `rvMvPauseRefusesAGlobalPauseNamingACurrency`<br>A protocol wide pause that names a currency is refused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-65](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L738-L748) `rvMvSetOtcPremiumLimitRefusesAZeroLimit`<br>A zero desk premium limit is refused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-66](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L750-L760) `rvMvSetOtcPremiumLimitRefusesALimitAboveItsSlot`<br>A desk premium limit wider than its 128 bit slot is refused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-67](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L762-L772) `rvMvSetOtcFloorsRefusesAFiatFloorAboveTheCeiling`<br>A fiat floor above the compiled ceiling is refused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-68](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L774-L784) `rvMvSetOtcFloorsRefusesARedemptionFloorAboveTheCeiling`<br>A redemption floor above the compiled ceiling is refused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-69](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L786-L800) `rvMvDeployHubToHeadroomRefusesAnAllocatorPastTheDefendCap`<br>An Allocator's defend from the hub is refused past the defend cap of its window. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-70](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_mark_termination.spec#L105-L117) `rvMvDeclareTerminationRefusesAnUncosignedCurrency`<br>A declared termination is refused for a currency the Guardian has not co-signed. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_mark_termination.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-70a](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_declare_cosign_lapse.spec#L19-L32) `rvMvDeclareTerminationRefusesALapsedCosign`<br>A declared termination is refused once the currency's co-sign is seven days old. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_declare_cosign_lapse.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-71](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L802-L816) `rvMvConvertExcessHeadroomRefusesAnEscrowWithinTheCap`<br>An excess headroom conversion is refused while the escrow sits within the reserve ratio cap. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_convert_excess_headroom.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-72](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L818-L832) `rvMvAddLiquidityRefusesATerminatedCurrency`<br>A Guarantor deposit is refused for a terminated currency. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-73](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L834-L846) `rvMvClaimBookRefusesALiveCurrency`<br>A Guarantor's book claim is refused while the currency is live. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-74](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_delist_holding_value.spec#L62-L78) `rvMvDelistAdapterRefusesAVenueWithAWatermark`<br>A delisting is refused while the venue carries a watermark it cannot retire with. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_delist_holding_value.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-75](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L848-L860) `rvMvDeployIdleRefusesAnAmountPastTheVenuesCap`<br>A deployment to a venue is refused past the venue's exposure cap. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-76](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L862-L876) `rvMvStepAdapterCapRefusesARaiseBeforeTheRampWindow`<br>A venue cap raise is refused before the ramp window since the last raise ends. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-77](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L878-L891) `rvMvStepAdapterCapRefusesARaiseOfAClosedVenue`<br>A venue cap raise is refused for a closed venue. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-78](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L893-L906) `rvMvStepAdapterCapRefusesAnUnlistedVenue`<br>A venue cap step is refused for a venue not listed. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-79](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L908-L920) `rvMvListAdapterRefusesAListedVenue`<br>A venue listing is refused for a venue already listed. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-80](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L922-L932) `rvMvListAdapterRefusesAGainCeilingAboveTheWhole`<br>A venue listing is refused for a gain ceiling above the whole. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-81](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L934-L947) `rvMvListAdapterRefusesAMaxAgeOutOfRange`<br>A venue listing is refused for a price age bound outside one day to thirty days. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-82](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L949-L961) `rvMvListAdapterRefusesAFreezeWindowAboveThePauseMax`<br>A venue listing is refused for a freeze window longer than the deployment's pause maximum. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-83](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L963-L975) `rvMvListAdapterRefusesAVenueOfAnotherCore`<br>A venue listing is refused for a venue that names another protocol. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-84](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L977-L989) `rvMvListAdapterRefusesAVenueOfAnotherUsdc`<br>A venue listing is refused for a venue that reports another USDC. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-85](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L991-L1003) `rvMvListAdapterRefusesAnAsynchronousVenue`<br>A venue listing is refused for a venue that does not settle at once. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-86](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1005-L1016) `rvMvExpansionRefusesInsideACoreDoor`<br>An expansion is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RV-88](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1018-L1029) `rvMvDrawFloatRefusesInsideACoreDoor`<br>A draw on the float is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-89](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1031-L1042) `rvMvAccrueManagerFeeRefusesInsideACoreDoor`<br>A manager fee accrual is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-90](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1044-L1055) `rvMvCollectManagerFeeRefusesInsideACoreDoor`<br>A manager fee collection is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-91](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1057-L1068) `rvMvReserveFloatRefusesInsideACoreDoor`<br>A float reservation is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-92](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1070-L1081) `rvMvReleaseFloatRefusesInsideACoreDoor`<br>A reservation release is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-93](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1083-L1094) `rvMvAddDepthRefusesInsideACoreDoor`<br>A depth addition is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-94](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1096-L1107) `rvMvRemoveDepthRefusesInsideACoreDoor`<br>A depth removal is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-95](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1109-L1120) `rvMvConvertExcessHeadroomRefusesInsideACoreDoor`<br>An excess headroom conversion is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-96](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1122-L1133) `rvMvDeployIdleRefusesInsideACoreDoor`<br>A deployment to a venue is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-97](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1135-L1146) `rvMvClaimFiatRefusesInsideACoreDoor`<br>A fiat claim is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-98](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1148-L1159) `rvMvClaimRentRefusesInsideACoreDoor`<br>A rent claim is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-99](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1161-L1174) `rvMvAddLiquidityRefusesInsideACoreDoor`<br>A Guarantor deposit is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-100](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1176-L1187) `rvMvRemoveLiquidityRefusesInsideACoreDoor`<br>A Guarantor withdrawal is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-101](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1189-L1200) `rvMvClaimBookRefusesInsideACoreDoor`<br>A Guarantor's book claim is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-102](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1202-L1213) `rvMvSweepssAMMRefusesInsideACoreDoor`<br>A sweep of the stable pool's excess is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-103](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1215-L1225) `rvMvExpansionRefusesAZeroAmount`<br>An expansion of a zero amount is refused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RV-104](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1227-L1237) `rvMvContractionRefusesAZeroAmount`<br>A contraction of a zero amount is refused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [MV-RV-105](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1239-L1254) `rvMvListAdapterRefusesACapAboveTheInitialShare`<br>With no venue listed and the exemption spent, a listing above the initial cap share is refused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-106](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1256-L1268) `rvMvDeployIdleRefusesAnUnlistedVenue`<br>A deployment to a venue not listed is refused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-107](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts.spec#L1270-L1282) `rvMvDelistAdapterRefusesAnUnlistedVenue`<br>A delisting of a venue not listed is refused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-108](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_mark_termination.spec#L119-L130) `rvMvMarkYieldRefusesInsideACoreDoor`<br>A yield mark is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_mark_termination.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-109](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_mark_termination.spec#L132-L143) `rvMvRealizeForLossRefusesInsideACoreDoor`<br>A loss realization is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_mark_termination.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-110](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_mark_termination.spec#L145-L156) `rvMvDeclareTerminationRefusesInsideACoreDoor`<br>A declared termination is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_mark_termination.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-111](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_mark_termination.spec#L158-L169) `rvMvEnforceTerminationRefusesInsideACoreDoor`<br>An enforced termination is refused while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_mark_termination.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-112](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_genesis.spec#L5-L17) `rvMvRegisterCurrencyRefusesACallerOtherThanTheFactory`<br>A currency registration is refused for any caller but the factory. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_genesis.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-113](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_genesis.spec#L19-L31) `rvMvRegisterCurrencyRefusesWhileTheProtocolIsPaused`<br>A currency registration is refused while the protocol is paused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_genesis.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-114](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_genesis.spec#L33-L45) `rvMvRegisterCurrencyRefusesARegisteredId`<br>A currency registration is refused for an id already registered. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_genesis.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-115](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_genesis.spec#L47-L59) `rvMvRegisterCurrencyRefusesAThetaFloorBelowTheCoreBound`<br>A currency registration is refused for a theta floor below the protocol's lowest admitted floor. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_genesis.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-129](./specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice.spec#L30-L46) `rvMvStepAdapterCapRefusesARaisePastTheStepOrTheCeiling`<br>A cap step refuses a raise past the ramp's ceiling or its step, each a share of the AUM. | <a href="./confs/MetaVifi/MetaVifi_venues_ayc/ayc_cap_slice_step_refusal.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-131](./specs/MetaVifi/MetaVifi_math/MetaVifi_math_slice_genesis.spec#L38-L49) `rvMvGenesisRefusesAZeroPoolLeg`<br>Construct refuses a genesis whose vpAMM FT side rounds to zero, a zero premium among them. | <a href="./confs/MetaVifi/MetaVifi_math/math_slice_genesis_zero_leg.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-132](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_hub_and_binders.spec#L8-L20) `rvMvPullFromHubRefusesMoreThanItsHub`<br>A pull from a hub is refused above the currency's own hub. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_pull_above_hub.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-133](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_hub_and_binders.spec#L22-L35) `rvMvABinderRefusesTheZeroAddress`<br>The vault, factory and keeper binders each refuse the zero address. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_binders_zero.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-134](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_nav_inside_door.spec#L8-L19) `rvMvNavRefusesInsideACoreDoor`<br>The protocol's NAV cannot be read while a protocol function is running. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_nav_inside_door.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-135](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_delist_holding_value.spec#L44-L60) `rvMvDelistAdapterRefusesAVenueHoldingValue`<br>A delisting is refused while the venue reports a live value, or a principal it cannot retire with. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_delist_holding_value.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-136](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_cap_cut_passes.spec#L8-L24) `rvMvACapCutAlwaysPasses`<br>Gas caps kept, a cap step at or under a listed venue's cap passes for a caller allowed at once. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_cap_cut_passes.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-137](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_deploy_untrusted_read.spec#L26-L38) `rvMvDeployIdleRefusesAnUntrustedRead`<br>A deployment to a venue is refused while the venue's read is not trusted. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_deploy_untrusted_read.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-138](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_deploy_cost_basis_cap.spec#L19-L32) `rvMvDeployIdleRefusesPastTheCapOnTheCostBasis`<br>A deployment is refused when the venue's principal and the amount together pass its cap. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_deploy_cost_basis_cap.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-141](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_registration_keys.spec#L70-L84) `rvMvKeyCheckRefusesAVpammKeyOffItsPairOrderOrHook`<br>The key check refuses a vpAMM key off the sorted FT-RT pair, a wrong order flag, or a foreign hook. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_registration_keys.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-142](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_registration_keys.spec#L86-L95) `rvMvKeyCheckRefusesAnSsammKeyOffItsPairOrUnbound`<br>The key check refuses a stable pool key off the sorted FT-rwaFiat pair or without its own hook. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_registration_keys.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-143](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_registration_keys.spec#L97-L105) `rvMvKeyCheckRefusesAVarqKeyWithAFee`<br>The key check refuses a VARQ key that charges a fee. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_registration_keys.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-144](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_registration_keys.spec#L107-L116) `rvMvKeyCheckRefusesAVarqKeyOffItsPairOrUnbound`<br>The key check refuses a VARQ key off the sorted FT-USDC pair, with no hook or another key's hook. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_registration_keys.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-145](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_registration_keys.spec#L118-L135) `rvMvKeyCheckRefusesNoWellFormedKeySet`<br>The key check refuses no key set whose three keys are well formed. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_registration_keys.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-146](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_delist_unread.spec#L35-L48) `rvMvDelistAdapterRefusesAVenueThatDoesNotAnswer`<br>A venue delisting is refused while the venue does not answer its valuation, unless the venue is empty (zero principal that answers, zero watermark). | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_delist_unread.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-151](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_status_short_return.spec#L31-L43) `rvMvAShortValueReturnNeverRevertsStatus`<br>A venue whose value read returns under 32 bytes never makes status revert. | <a href="./confs/MetaVifi/MetaVifi_venues/venue_status_short_return_admitted.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Known issue #316](#issue-316) |
| [MV-RV-152](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_genesis_theta_ceiling.spec#L14-L25) `rvMvRegisterCurrencyRefusesAThetaFloorAboveTheCoreBound`<br>A currency registration is refused for a theta floor above the core's highest admitted floor. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_genesis_theta_ceiling.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-153](./specs/MetaVifi/MetaVifi_reverts_redeemers_refused/MetaVifi_reverts_payouts_while_redeemers_refused.spec#L8-L22) `rvMvCollectManagerFeeRefusesWhileTheVaultRefusesItsRedeemers`<br>CollectManagerFee refuses while the vault's liquidity report reads backing below its reservation. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <a href="./confs/MetaVifi/MetaVifi_reverts_redeemers_refused/reverts_payouts_while_redeemers_refused.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> [Issue #39](#issue-audit-39) |
| [MV-RV-154](./specs/MetaVifi/MetaVifi_reverts_redeemers_refused/MetaVifi_reverts_payouts_while_redeemers_refused.spec#L24-L38) `rvMvClaimFiatRefusesWhileTheVaultRefusesItsRedeemers`<br>ClaimFiat refuses while the vault's liquidity report reads backing below its reservation. | <a href="./confs/MetaVifi/MetaVifi_reverts_redeemers_refused/reverts_payouts_while_redeemers_refused_fund_exact_top_up.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Issue #39](#issue-audit-39), limit of the fix |
| [MV-RV-155](./specs/MetaVifi/MetaVifi_venues_payable/MetaVifi_venue_slice_payable_fund.spec#L33-L44) `rvMvAPayoutNeverRefusesWhileTheVenuesCanPayIt`<br>A payout never refuses while the idle USDC and the venues' payable amounts cover it. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/MetaVifi/MetaVifi_venues_payable/venue_slice_payable_fund.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> [Issue #36](#issue-audit-36) |
| [MV-RV-156](./specs/MetaVifi/MetaVifi_reverts_redeemers_refused/MetaVifi_reverts_rent_while_redeemers_refused.spec#L8-L22) `rvMvClaimRentPaysNothingWhileTheVaultRefusesItsRedeemers`<br>ClaimRent pays no rent while the vault's liquidity report reads backing below its reservation. | <a href="./confs/MetaVifi/MetaVifi_reverts_redeemers_refused/reverts_rent_while_redeemers_refused_fund_exact_top_up.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Issue #39](#issue-audit-39), limit of the fix |
| [MV-RV-159](./specs/MetaVifi/MetaVifi_raise/MetaVifi_capacity_draw.spec#L22-L33) `rvMvAVaultDrawOfTheWholeCeilingGoesThrough`<br>The vault can draw the whole float the draw ceiling announces while the core's idle USDC covers it. | <a href="./confs/MetaVifi/MetaVifi_raise/capacity_draw.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-163](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_guarantor_payout_core.spec#L9-L34) `rvMvTheCoreAddsNoRefusalToAGuarantorPayout`<br>The core adds no refusal to a Guarantor payout the hook makes, terminated or with theta readable. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_guarantor_payout_core.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-173](./specs/MetaVifi/MetaVifi_depth/MetaVifi_depth_slice_theta_answers.spec#L55-L66) `rvMvTheThetaReadAnswersAtALiveCurrency`<br>A live currency answers its theta read without a revert. | <a href="./confs/MetaVifi/MetaVifi_depth/depth_slice_theta_answers.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-245](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_relist_retired.spec#L21-L35) `rvMvListAdapterRefusesAVenueItsDelistingRetired`<br>A venue a delisting retired is refused when governance lists it again. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_relist_retired.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-246](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_otc_zero_fee.spec#L10-L22) `rvMvSetOtcPricesRefusesANonzeroPriceWhileTheFeeIsZero`<br>Setting the desk's prices is refused for any nonzero price while the currency's fee is zero. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_otc_zero_fee.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-247](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_binders_once_set.spec#L10-L20) `rvMvASecondVaultBindingReverts`<br>Once a vault is bound, the core refuses every further vault binding. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_binders_once_set.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-248](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_binders_once_set.spec#L22-L32) `rvMvASecondFactoryBindingReverts`<br>Once a factory is bound, the core refuses every further factory binding. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_binders_once_set.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-249](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_binders_once_set.spec#L34-L44) `rvMvASecondKeeperBindingReverts`<br>Once a keeper is bound, the core refuses every further keeper binding. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_binders_once_set.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-250](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_deposit_floor.spec#L10-L25) `rvMvAddLiquidityRefusesFewerSharesThanItsFloor`<br>A Guarantor deposit that would mint the owner fewer shares than its floor is refused. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_deposit_floor.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-251](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_premium_setter_deprecated.spec#L8-L14) `rvMvSetOtcPremiumLimitRevertsForEveryCallerAndArgument`<br>The deprecated OTC premium limit setter reverts for every caller and argument. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_premium_setter_deprecated.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-RV-252](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_binders_governance.spec#L10-L19) `rvMvAVaultBindingRefusesACallerTheGovernanceDoesNotAllow`<br>The core refuses a vault binding from a caller the governance does not allow at once. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_binders_governance.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-253](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_binders_governance.spec#L21-L30) `rvMvAFactoryBindingRefusesACallerTheGovernanceDoesNotAllow`<br>The core refuses a factory binding from a caller the governance does not allow at once. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_binders_governance.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MV-RV-254](./specs/MetaVifi/MetaVifi_reverts/MetaVifi_reverts_binders_governance.spec#L32-L41) `rvMvAKeeperBindingRefusesACallerTheGovernanceDoesNotAllow`<br>The core refuses a keeper binding from a caller the governance does not allow at once. | <a href="./confs/MetaVifi/MetaVifi_reverts/reverts_binders_governance.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Access Control

| Properties | Status |
|---|---|
| [MV-AC-01](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_access_control.spec#L9-L22) `acMvOnlyTheGovernanceMovesTheProtocolPause`<br>The protocol-wide pause changes only in a call the governance allows for that function. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-AC-02](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_access_control.spec#L24-L37) `acMvOnlyTheGovernanceMovesACurrencysPause`<br>A currency's pause changes only in a call the governance allows for that function. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-AC-03](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_access_control.spec#L39-L52) `acMvOnlyTheGovernanceMovesATerminationCosign`<br>A currency's termination co-sign changes only in a call the governance allows for that function. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-AC-04](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_access_control.spec#L54-L67) `acMvOnlyTheGovernanceMovesAVenuesListing`<br>A venue's listing changes only in a call the governance allows for that function. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-AC-05](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_access_control.spec#L69-L82) `acMvOnlyTheGovernanceMovesAVenuesExposureCap`<br>A venue's exposure cap changes only in a call the governance allows for that function. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-AC-06](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_access_control.spec#L84-L97) `acMvOnlyTheGovernanceMovesTheOtcPremiumLimit`<br>A currency's OTC premium limit changes only in a call the governance allows for that function. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-AC-07](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_access_control.spec#L99-L112) `acMvOnlyTheGovernanceMovesTheOtcFiatFloor`<br>A currency's OTC parked fiat floor changes only in a call the governance allows for that function. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-AC-08](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_access_control.spec#L114-L127) `acMvOnlyTheGovernanceMovesTheDefendSpend`<br>A currency's defend budget spend changes only in a call the governance allows for that function. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-AC-09](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_access_control.spec#L129-L141) `acMvOnlyTheVaultMovesTheReservation`<br>The float reservation changes only in a call by the vault. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-AC-10](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_access_control.spec#L143-L155) `acMvOnlyTheVaultFillsTheManagerPurse`<br>The manager's fee purse grows only in a call by the vault. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-AC-11](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_access_control.spec#L157-L169) `acMvOnlyTheGovernanceDrainsTheManagerPurse`<br>The manager's fee purse shrinks only in a call the governance allows for that function. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MV-AC-12](./specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_access_control.spec#L171-L185) `acMvFloatGrowsOnlyByTheVaultOrTheGovernance`<br>The float grows only in a call by the vault or one the governance allows for that function. | <a href="./confs/MetaVifi/MetaVifi_access_and_reach/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |

### ERC4626Adapter

- **Models**
  - Core model: 128-bit amounts
  - Valid state: selector-less calls as `asset()` or `approve`
- **Premises**
  - Real-core facts assumed: float, watermarks, ceilings
- **Bounds**
  - Tokens fee-free, non-rebasing, never blocking
  - Balances within 128 bits, 18 decimals at most
  - Five holders per token at most

#### Valid State

| Properties | Status |
|---|---|
| [AY-VS-03](./specs/ayc/ERC4626Adapter/ERC4626Adapter_valid_state.spec#L6-L9) `vaultAssetIsTheAdaptersUsdc`<br>The adapter's vault takes the adapter's USDC as its asset. | <a href="./confs/ayc/ERC4626Adapter/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [AY-VS-04](./specs/ayc/ERC4626Adapter/ERC4626Adapter_valid_state.spec#L11-L14) `adapterCoreAndUsdcAreNonzero`<br>The adapter's protocol and USDC addresses are never zero. | <a href="./confs/ayc/ERC4626Adapter/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Variable Transitions

| Properties | Status |
|---|---|
| [EA-VT-01](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L19-L20) `vtAyBasisRisesOnlyThroughDeposit`<br>Only a deposit raises the adapter's cost basis. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-VT-02](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L21-L22) `vtAyBasisFallsOnlyThroughWithdrawExact`<br>Only a withdrawal lowers the adapter's cost basis. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### High Level

| Properties | Status |
|---|---|
| [EA-HL-01](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L23-L24) `hlAyValuationNeverExceedsTheGainCeiling`<br>★ The adapter never values its position above its cost basis plus the gain its admission allows. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-HL-02](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L25-L26) `hlAyDepositLeavesTheAdaptersUsdcUnchanged`<br>A deposit leaves the adapter holding exactly the USDC it held before. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-HL-03](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L27-L28) `hlAyWithdrawalLeavesTheAdaptersUsdcUnchanged`<br>A withdrawal paid to another account leaves the adapter's USDC unchanged. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Unit Tests

| Properties | Status |
|---|---|
| [EA-UT-01](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L29-L30) `utAyDepositRaisesTheBasisByItsAmount`<br>A deposit raises the adapter's cost basis by exactly the amount deposited. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-UT-02](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L31-L32) `utAyWithdrawalCutsTheBasisToTheShareOfValueLeft`<br>A withdrawal scales the cost basis by the share of the capped valuation it leaves. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-UT-03](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L33-L34) `utAyDepositPullsExactlyItsAmountFromTheCore`<br>A deposit pulls exactly the amount deposited from the protocol. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-UT-04](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L35-L36) `utAyDepositMovesItsAmountIntoTheVenue`<br>A deposit moves exactly its amount to the venue's USDC holder. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-UT-05](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L37-L38) `utAyWithdrawalDeliversExactlyItsAmountToTheReceiver`<br>A withdrawal delivers exactly the amount asked to the receiver it names. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-UT-06](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L39-L40) `utAyWithdrawalReportsTheFallOfItsValuationAsConsumed`<br>A withdrawal reports as consumed the fall in capped valuation, or zero for a zero withdrawal. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-UT-07](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L41-L42) `utAyDepositMovesNoOtherAccountsUsdc`<br>A deposit moves the USDC of no account but the protocol and the venue's USDC holder. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-UT-08](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L43-L44) `utAyWithdrawalMovesNoOtherAccountsUsdc`<br>A withdrawal moves the USDC of no account but the receiver and the venue's USDC holder. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-UT-09](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L45-L46) `utAyVenueReportsItSettlesSynchronously`<br>The adapter reports that it settles every withdrawal in the calling transaction. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [AY-UT-10](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L60-L67) `utAyVaultPriceIsCurrentAtEveryBlock`<br>ERC4626Adapter always reports its price as updated at the current block. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-UT-10](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_accounting.spec#L14-L21) `utAyAnExactWithdrawalConsumesAtMostItsUsdcPlusOneUnit`<br>An exact withdrawal from an AYC venue consumes at most the USDC it pays plus one raw unit. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/ayc/ERC4626Adapter/properties_accounting.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> [Issue #24](#issue-audit-24) |
| [EA-UT-10a](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_accounting_two_units.spec#L16-L23) `utAyAnExactWithdrawalConsumesAtMostItsUsdcPlusTwoUnits`<br>An exact withdrawal from an AYC venue consumes at most the USDC it pays plus two raw units. | <a href="./confs/ayc/ERC4626Adapter/properties_accounting_two_units.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [AY-UT-11](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L69-L79) `utAyVaultReportsItsWithdrawLimit`<br>ERC4626Adapter reports as withdrawable now exactly the limit its vault sets for it. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-UT-11](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_basis.spec#L16-L26) `utAyAPullThatZeroesTheBasisLeavesTheSharesWorthNothing`<br>A pull of at least an AYC venue's valuation that zeroes its basis leaves its shares worth nothing. | <a href="./confs/ayc/ERC4626Adapter/properties_basis.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Issue #12](#issue-audit-12), acknowledged remainder |
| [AY-UT-12](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L81-L95) `utAyVaultPositionIsValuedAtItsPreviewCappedAtTheCeiling`<br>ERC4626Adapter values shares at redemption preview, capped at the gain ceiling, zero with no basis. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-UT-12](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_deposit.spec#L16-L26) `utAyADepositRaisesTheSharesValueByItsUsdcLessOneUnit`<br>A deposit into an AYC venue raises the value of its shares by at least its USDC less one raw unit. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/ayc/ERC4626Adapter/properties_deposit.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> [Issue #23](#issue-audit-23) |
| [EA-UT-12a](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_deposit_two_units.spec#L16-L26) `utAyADepositRaisesTheSharesValueByItsUsdcLessTwoUnits`<br>A deposit into an AYC venue raises its shares' value by at least its USDC less two raw units. | <a href="./confs/ayc/ERC4626Adapter/properties_deposit_two_units.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-UT-13](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_sweep.spec#L18-L26) `utAyASweepWithNoBasisGoesThroughWhenItsSharesRedeemForNoUsdc`<br>A sweep of a venue with no basis goes through when its leftover shares redeem for no USDC. | <a href="./confs/ayc/ERC4626Adapter/properties_sweep.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Issue #12](#issue-audit-12), limit of the fix |

#### Reachability

| Properties | Status |
|---|---|
| [EA-RC-02](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L47-L48) `rcAyTheCoreCanWithdrawPartOfThePosition`<br>The protocol can withdraw part of the position and keep part of its cost basis. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-RC-03](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L49-L50) `rcAyTheCoreCanEmptyThePosition`<br>The protocol can clear a nonzero cost basis with a withdrawal. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-RC-04](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L51-L52) `rcAyTheCoreCanWithdrawFromAVenueValuedAtItsGainCeiling`<br>The protocol can withdraw from a position valued at its full gain ceiling. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-RC-05](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_accounting.spec#L23-L30) `rcAyAnExactWithdrawalCanConsumeMoreThanItsUsdcPlusOneUnit`<br>An exact withdrawal from an AYC venue can consume more than the USDC it pays plus one raw unit. | <a href="./confs/ayc/ERC4626Adapter/properties_accounting.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-RC-05a](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_accounting_two_units_supported.spec#L17-L27) `rcAyAnExactWithdrawalFromASupportedVaultCanConsumeTwoUnitsAboveItsUsdc`<br>An exact withdrawal from a supported AYC venue can consume two raw units above the USDC it pays. | <a href="./confs/ayc/ERC4626Adapter/properties_accounting_two_units_supported.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [EA-RC-06](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_basis.spec#L30-L40) `rcAyAPullThatZeroesTheBasisCanLeaveTheSharesValue`<br>A pull of at least an AYC venue's valuation can zero its basis while its shares keep value. | <a href="./confs/ayc/ERC4626Adapter/properties_basis.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-RC-06a](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_sweep_value.spec#L19-L30) `rcAyASweepWithNoBasisCanPayTheCoreAValueAboveZero`<br>A sweep of an AYC venue with no basis can pay the core a value above zero. | <a href="./confs/ayc/ERC4626Adapter/properties_sweep_value.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-RC-07](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_deposit.spec#L30-L40) `rcAyADepositCanAddLessValueToTheSharesThanItsUsdcLessOneUnit`<br>A deposit into an AYC venue can add less value to its shares than its USDC less one raw unit. | <a href="./confs/ayc/ERC4626Adapter/properties_deposit.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-RC-07a](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_deposit_two_units.spec#L30-L40) `rcAyADepositCanGoThroughWithTheSharesValueTwoUnitsShort`<br>A deposit into an AYC venue can go through with its shares' value two raw units short of its USDC. | <a href="./confs/ayc/ERC4626Adapter/properties_deposit_two_units.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-RC-08](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_capacity.spec#L17-L30) `rcAyTheCoreCanWithdrawTheVaultsReportedLimit`<br>The core can withdraw the vault's reported limit through the adapter. | <a href="./confs/ayc/ERC4626Adapter/properties_capacity.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-RC-08a](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_supported_vault.spec#L44-L59) `rcAyTheCoreCanWithdrawASupportedVaultsReportedLimit`<br>The core can withdraw a supported vault's reported limit through the adapter. | <a href="./confs/ayc/ERC4626Adapter/properties_supported_vault.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [EA-RC-09](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_sweep.spec#L30-L40) `rcAyASweepWithNoBasisCanGoThroughWhileItsSharesRedeemForNoUsdc`<br>A sweep of a venue with no basis can go through while its leftover shares redeem for no USDC. | <a href="./confs/ayc/ERC4626Adapter/properties_sweep.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [EA-RC-10](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_sweep_basis.spec#L29-L39) `rcAyTheCoresSweepOfAVenueWithABasisCanBeRefused`<br>The core's sweep of an AYC venue can be refused while the venue carries a basis. | <a href="./confs/ayc/ERC4626Adapter/properties_sweep_basis.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Reverts

| Properties | Status |
|---|---|
| [EA-RV-01](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L53-L54) `rvAyWithdrawExactRefusesAPaymentToTheVenuesOwnHolder`<br>The adapter refuses a nonzero withdrawal paid to the venue's USDC holder. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [AY-RV-02](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L99-L119) `rvAyDepositIntoTheVaultFailsOnlyForAStrangerAnOverflowOrARefusingVault`<br>Only a stranger, a basis overflow or the vault's refusal fails a funded ERC4626Adapter deposit. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [AY-RV-02a](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_supported_vault.spec#L18-L40) `rvAyDepositIntoASupportedVaultFailsOnlyForAStrangerAnOverflowOrARefusingVault`<br>Only a stranger, an overflow or a refusing vault fails a funded deposit into a supported vault. | <a href="./confs/ayc/ERC4626Adapter/properties_supported_vault.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [EA-RV-03](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_sweep_basis.spec#L16-L25) `rvAyASweepOfAVenueWithABasisIsRefused`<br>A sweep of an AYC venue that still carries a basis is refused. | <a href="./confs/ayc/ERC4626Adapter/properties_sweep_basis.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Access Control

| Properties | Status |
|---|---|
| [EA-AC-01](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L55-L56) `acAyNoCallerButTheCoreGetsThroughADoor`<br>★ No caller but the protocol completes any of the adapter's money-moving functions. | <a href="./confs/ayc/ERC4626Adapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

### SusdsAdapter

- **Models**
  - Core model: 128-bit amounts
  - Valid state: selector-less calls as USDC's, sUSDS's `approve`
- **Premises**
  - Real-core facts assumed: float, watermarks, ceilings
  - Spark PSM3 swaps honouring own min-out, max-in gates
- **Bounds**
  - Tokens fee-free, non-rebasing, never blocking
  - Balances within 128 bits, 18 decimals at most
  - Five holders per token at most

#### Valid State

| Properties | Status |
|---|---|
| [AY-VS-01](./specs/ayc/SusdsAdapter/SusdsAdapter_valid_state.spec#L6-L9) `premiumBoundIsAtMostTheMaximum`<br>The adapter's premium bound is at most 5000 bps. | <a href="./confs/ayc/SusdsAdapter/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [AY-VS-02](./specs/ayc/SusdsAdapter/SusdsAdapter_valid_state.spec#L11-L14) `adapterUsdcIsTheBaseUsdc`<br>The adapter's USDC is the Base USDC token its swaps name. | <a href="./confs/ayc/SusdsAdapter/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [AY-VS-05](./specs/ayc/SusdsAdapter/SusdsAdapter_valid_state.spec#L16-L19) `adapterCoreIsNonzero`<br>The adapter's protocol address is never zero. | <a href="./confs/ayc/SusdsAdapter/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Variable Transitions

| Properties | Status |
|---|---|
| [SA-VT-01](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L18-L19) `vtAyBasisRisesOnlyThroughDeposit`<br>Only a deposit raises the adapter's cost basis. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-VT-02](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L20-L21) `vtAyBasisFallsOnlyThroughWithdrawExact`<br>Only a withdrawal lowers the adapter's cost basis. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### High Level

| Properties | Status |
|---|---|
| [SA-HL-01](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L22-L23) `hlAyValuationNeverExceedsTheGainCeiling`<br>★ The adapter never values its position above its cost basis plus the gain its admission allows. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-HL-02](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L24-L25) `hlAyDepositLeavesTheAdaptersUsdcUnchanged`<br>A deposit leaves the adapter holding exactly the USDC it held before. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-HL-03](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L26-L27) `hlAyWithdrawalLeavesTheAdaptersUsdcUnchanged`<br>A withdrawal paid to another account leaves the adapter's USDC unchanged. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Unit Tests

| Properties | Status |
|---|---|
| [SA-UT-01](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L28-L29) `utAyDepositRaisesTheBasisByItsAmount`<br>A deposit raises the adapter's cost basis by exactly the amount deposited. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-UT-02](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L30-L31) `utAyWithdrawalCutsTheBasisToTheShareOfValueLeft`<br>A withdrawal scales the cost basis by the share of the capped valuation it leaves. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-UT-03](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L32-L33) `utAyDepositPullsExactlyItsAmountFromTheCore`<br>A deposit pulls exactly the amount deposited from the protocol. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-UT-04](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L34-L35) `utAyDepositMovesItsAmountIntoTheVenue`<br>A deposit moves exactly its amount to the venue's USDC holder. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-UT-05](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L36-L37) `utAyWithdrawalDeliversExactlyItsAmountToTheReceiver`<br>A withdrawal delivers exactly the amount asked to the receiver it names. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-UT-06](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L38-L39) `utAyWithdrawalReportsTheFallOfItsValuationAsConsumed`<br>A withdrawal reports as consumed the fall in capped valuation, or zero for a zero withdrawal. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-UT-07](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L40-L41) `utAyDepositMovesNoOtherAccountsUsdc`<br>A deposit moves the USDC of no account but the protocol and the venue's USDC holder. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-UT-08](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L42-L43) `utAyWithdrawalMovesNoOtherAccountsUsdc`<br>A withdrawal moves the USDC of no account but the receiver and the venue's USDC holder. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-UT-09](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L44-L45) `utAyVenueReportsItSettlesSynchronously`<br>The adapter reports that it settles every withdrawal in the calling transaction. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-UT-10](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate.spec#L13-L23) `utAySusdsAPullThatZeroesTheBasisLeavesNoSusdsOfValue`<br>A pull of at least the sUSDS venue's valuation that zeroes its basis leaves no sUSDS of value. | <a href="./confs/ayc/SusdsAdapter/properties_rate.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Issue #12](#issue-audit-12), acknowledged remainder |
| [SA-UT-10a](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate_sweep.spec#L16-L32) `utAySusdsASweepWithNoBasisPaysTheCoreAllItsSusdsIsWorth`<br>A sweep of the sUSDS venue with no basis pays the core the whole worth of its sUSDS and leaves none. | <a href="./confs/ayc/SusdsAdapter/properties_rate_sweep.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-UT-11](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate_bracket.spec#L55-L67) `utAySusdsADepositRaisesTheValueByItsUsdcLessThePremiumBound`<br>A deposit raises the sUSDS position's value by at least its USDC less the premium bound. | <a href="./confs/ayc/SusdsAdapter/properties_rate_bracket.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-UT-12](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_friction_two_units.spec#L15-L22) `utAySusdsAnExactWithdrawalConsumesAtMostItsUsdcPlusTwoUnits`<br>An exact withdrawal from the sUSDS venue consumes at most the USDC it pays plus two raw units. | <a href="./confs/ayc/SusdsAdapter/properties_friction_two_units.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [AY-UT-13](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L59-L69) `utAySusdsReportsThePocketsUsdcAsWithdrawable`<br>SusdsAdapter reports as withdrawable now exactly the USDC PSM3 holds at its pocket. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-UT-13](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate_above_bound.spec#L18-L28) `utAySusdsAWholePullConsumesExactlyItsPay`<br>A pull of the position's whole counted value consumes exactly the USDC it pays, at any rate. | <a href="./confs/ayc/SusdsAdapter/properties_rate_above_bound.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [AY-UT-14](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L71-L84) `utAySusdsPositionIsValuedAtItsPreviewCappedAtTheCeiling`<br>SusdsAdapter values sUSDS at PSM3's USDC swap preview, capped at the gain ceiling, zero if no basis. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-UT-14](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_friction_uncapped.spec#L17-L29) `utAySusdsAPullAboveTheCeilingKeepsTheBookedValueLessItsUsdcAndTwoUnits`<br>From a start above the gain ceiling, a sUSDS pull leaves the venue's whole value at least its capped value before, less the USDC it pays and two raw units. | <a href="./confs/ayc/SusdsAdapter/properties_friction_uncapped.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [AY-UT-15](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L86-L96) `utAyDepositThroughPsm3AsksForParLessThePremiumBound`<br>SusdsAdapter asks PSM3, as the least sUSDS a deposit accepts, for par less its premium bound. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [AY-UT-16](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L98-L106) `utAyWithdrawalThroughPsm3SpendsAtMostPar`<br>SusdsAdapter caps the sUSDS PSM3 may take for a withdrawal at par. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [AY-UT-17](./specs/ayc/SusdsAdapter/SusdsAdapter_price_time.spec#L9-L17) `utAySusdsReportsTheRateProvidersRhoAsItsPriceTime`<br>SusdsAdapter reports as its price time the rho its rate provider relays. | <a href="./confs/ayc/SusdsAdapter/price_time.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Reachability

| Properties | Status |
|---|---|
| [SA-RC-02](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L46-L47) `rcAyTheCoreCanWithdrawPartOfThePosition`<br>The protocol can withdraw part of the position and keep part of its cost basis. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-RC-03](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L48-L49) `rcAyTheCoreCanEmptyThePosition`<br>The protocol can clear a nonzero cost basis with a withdrawal. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-RC-04](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L50-L51) `rcAyTheCoreCanWithdrawFromAVenueValuedAtItsGainCeiling`<br>The protocol can withdraw from a position valued at its full gain ceiling. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-RC-06](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_capacity.spec#L18-L30) `rcAySusdsTheCoreCanWithdrawThePocketsPayUpToTheValue`<br>The core can withdraw the pocket's pay up to the position's value through the adapter. | <a href="./confs/ayc/SusdsAdapter/properties_capacity.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-RC-06a](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate_reverts.spec#L45-L59) `rcAySusdsAtOneRateTheCoreCanWithdrawThePocketsPayUpToTheValue`<br>Within the premium bound, the core can take the pocket's pay up to the value through the adapter. | <a href="./confs/ayc/SusdsAdapter/properties_rate_reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-RC-07](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate.spec#L27-L37) `rcAySusdsAPullThatZeroesTheBasisCanLeaveTheSusdsValue`<br>A pull of at least the sUSDS venue's valuation can zero its basis while its sUSDS keeps value. | <a href="./confs/ayc/SusdsAdapter/properties_rate.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-RC-07a](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate_sweep.spec#L36-L47) `rcAySusdsASweepWithNoBasisCanPayTheCoreAValueAboveZero`<br>A sweep of the sUSDS venue with no basis can pay the core a value above zero. | <a href="./confs/ayc/SusdsAdapter/properties_rate_sweep.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-RC-08](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate_whole_pull.spec#L16-L28) `rcAySusdsTheCoreCanWithdrawTheWholeCountedValue`<br>The core can withdraw the position's whole counted value through the adapter. | <a href="./confs/ayc/SusdsAdapter/properties_rate_whole_pull.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-RC-08a](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate_whole_pull.spec#L30-L43) `rcAySusdsInWholeUnitsTheCoreCanWithdrawTheWholeCountedValue`<br>Held in whole raw units at par, the position's whole counted value can be pulled by the core. | <a href="./confs/ayc/SusdsAdapter/properties_rate_whole_pull.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-RC-08b](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate_whole_pull_bound.spec#L18-L32) `rcAySusdsWithinThePremiumBoundTheCoreCanWithdrawTheWholeCountedValue`<br>Within the premium bound, the position's whole counted value can be pulled by the core. | <a href="./confs/ayc/SusdsAdapter/properties_rate_whole_pull_bound.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-RC-09a](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate_above_bound_need.spec#L19-L39) `rcAySusdsPastTwiceParAPartOfTheNeedCanBeRefusedWhileTheWholePullPays`<br>Past twice par, a part the core needs can be refused while the pull of the whole counted value pays. | <a href="./confs/ayc/SusdsAdapter/properties_rate_above_bound_need.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-RC-10](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate_fund_fallback.spec#L20-L36) `rcAySusdsWithThePocketBelowTheValueTheFundsPartCanBeRefused`<br>With the pocket below the counted value, the venue can refuse the part the core's fund asks. | <a href="./confs/ayc/SusdsAdapter/properties_rate_fund_fallback.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SA-RC-11](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate_sweep_basis.spec#L28-L38) `rcAySusdsTheCoresSweepOfAVenueWithABasisCanBeRefused`<br>The core's sweep of the sUSDS venue can be refused while the venue carries a basis. | <a href="./confs/ayc/SusdsAdapter/properties_rate_sweep_basis.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-RC-14](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_friction_two_units.spec#L24-L31) `rcAySusdsAnExactWithdrawalCanConsumeMoreThanItsUsdc`<br>An exact withdrawal from the sUSDS venue can consume more than the USDC it pays. | <a href="./confs/ayc/SusdsAdapter/properties_friction_two_units_reach.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-RC-15](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_friction_uncapped.spec#L33-L46) `rcAySusdsAPullAboveTheCeilingCanSpendMoreThanTwoUnitsOverItsUsdc`<br>From a start above the gain ceiling, a sUSDS pull can spend more than two raw units of the venue's whole value above the USDC it pays. | <a href="./confs/ayc/SusdsAdapter/properties_friction_uncapped.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Reverts

| Properties | Status |
|---|---|
| [SA-RV-01](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L52-L53) `rvAyWithdrawExactRefusesAPaymentToTheVenuesOwnHolder`<br>The adapter refuses a nonzero withdrawal paid to the venue's USDC holder. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [AY-RV-03](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L110-L134) `rvAyDepositThroughPsm3FailsOnlyOnTheCallerAnOverflowNothingOrTheQuote`<br>Only a stranger, an overflow, no USDC or a low or unpaid quote fails a funded SusdsAdapter deposit. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [AY-RV-03a](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate_reverts.spec#L17-L41) `rvAyDepositThroughPsm3AtOneRateFailsOnlyOnTheCallerAnOverflowNothingOrTheQuote`<br>At one PSM3 rate a funded, approved deposit fails only on a stranger, overflow, no USDC, bad quote. | <a href="./confs/ayc/SusdsAdapter/properties_rate_reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SA-RV-05](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate_sweep_basis.spec#L15-L24) `rvAySusdsASweepOfAVenueWithABasisIsRefused`<br>A sweep of the sUSDS venue that still carries a basis is refused. | <a href="./confs/ayc/SusdsAdapter/properties_rate_sweep_basis.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Access Control

| Properties | Status |
|---|---|
| [SA-AC-01](./specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L54-L55) `acAyNoCallerButTheCoreGetsThroughADoor`<br>★ No caller but the protocol completes any of the adapter's money-moving functions. | <a href="./confs/ayc/SusdsAdapter/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

### OracleGate

- **Models**
  - OracleZk model: registerProofRequest skips checks
  - Skipped checks: verifier, hash, prefix
- **Premises**
  - Real OracleZk assumed: no future-stamped gate prints

#### Valid State

| Properties | Status |
|---|---|
| [OG-VS-01](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L8-L11) `registeredBandAtLeastMinimum`<br>A registered currency's band is never below the smallest band the gate allows. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-02](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L13-L16) `registeredBandAtMostMaximum`<br>A registered currency's band never exceeds the widest band the gate allows. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-03](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L18-L21) `registeredMoveBudgetAtLeastMinimum`<br>A registered currency's move budget per window is never below the smallest budget the gate allows. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-04](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L23-L26) `registeredMoveBudgetAtMostMaximum`<br>A registered currency's move budget per window never exceeds the largest budget the gate allows. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-05](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L28-L31) `registeredObservationAgeAtLeastMinimum`<br>A registered currency's maximum print age is never below the shortest age the gate allows. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-06](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L33-L36) `registeredObservationAgeAtMostMaximum`<br>A registered currency's maximum print age never exceeds the longest age the gate allows. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-07](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L38-L41) `registeredMoveWindowAtLeastMinimum`<br>A registered currency's move window is never shorter than the shortest window the gate allows. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-08](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L43-L46) `registeredMoveWindowAtMostMaximum`<br>A registered currency's move window is never longer than the longest window the gate allows. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-09](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L48-L51) `registeredStalenessAgeAtLeastMinimum`<br>A registered currency's staleness age is never below the shortest age the gate allows. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-10](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L53-L56) `registeredStalenessAgeAtMostMaximum`<br>A registered currency's staleness age never exceeds the longest age the gate allows. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-11](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L58-L61) `registeredStalenessAgeExceedsObservationAge`<br>A registered currency's staleness age is always longer than its maximum print age. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-12](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L63-L66) `startedWindowImpliesPositiveRate`<br>A currency whose move window has started has a positive accepted rate. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-13](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L68-L71) `acceptanceNotAfterNow`<br>The gate never records an acceptance later than the current block. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-14](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L73-L79) `registeredAcceptanceAboveEnvFloor`<br>A registered currency's last acceptance time is at least the assumed earliest block time. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-15](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L81-L87) `acceptedPublicationNotAfterAcceptance`<br>The signed time behind the accepted rate is never later than the acceptance itself. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-16](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L89-L95) `acceptedPrintObservedWithinLongestAgeOfAcceptance`<br>A price update is accepted within the gate's longest allowed age after its signed time. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [OG-VS-16a](./specs/oracle/OracleGate/OracleGate_valid_state_fixed_clocks.spec#L17-L26) `acceptedPrintObservedWithinTheLongestAgeAndOneDelayOfAcceptance`<br>A price update goes live within the gate's longest allowed age and one delay after its signed time. | <a href="./confs/oracle/OracleGate/valid_state_fixed_clocks.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-17](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L97-L100) `registeredAcceptanceBeforeWindowEnd`<br>A registered currency's current move window always ends after its last acceptance. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [OG-VS-17a](./specs/oracle/OracleGate/OracleGate_valid_state_fixed_clocks.spec#L28-L36) `registeredAcceptanceBeforeWindowEndUnlessTheWindowEnded`<br>A registered currency's live rate went live before its move window ends, unless that window has ended. | <a href="./confs/oracle/OracleGate/valid_state_fixed_clocks.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-18](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L102-L108) `registeredWindowEndWithinLongestWindowOfNow`<br>A registered currency's move window ends at most the longest window the gate allows after now. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-19](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L110-L116) `spentMoveBudgetAtMostLargestBudget`<br>The moves spent in a window never exceed the largest move budget the gate allows. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-20](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L118-L121) `spentMoveBudgetImpliesAnAcceptedPrint`<br>Moves are spent in a window only once a price update has been accepted. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [OG-VS-23](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L123-L129) `unregisteredCurrencyHasAnEmptyRow`<br>An unregistered currency holds no guard, clocks, window or spent moves. | <a href="./confs/oracle/OracleGate/valid_state_unregistered_row.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-24](./specs/oracle/OracleGate/OracleGate_valid_state_band_within_budget.spec#L12-L15) `registeredBandWithinMoveBudget`<br>A registered currency's band never exceeds its move budget per window. | <a href="./confs/oracle/OracleGate/valid_state_band_within_budget.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-25](./specs/oracle/OracleGate/OracleGate_valid_state_pending_order.spec#L12-L15) `pendingPrintSignedAfterTheLiveOne`<br>A print waiting to go live was signed after the print behind the live rate. | <a href="./confs/oracle/OracleGate/valid_state_pending_order.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-26](./specs/oracle/OracleGate/OracleGate_valid_state_pending_order.spec#L17-L23) `pendingDeadlineAfterTheLiveClock`<br>A print waiting to go live has its deadline after the moment the live rate went live. | <a href="./confs/oracle/OracleGate/valid_state_pending_order.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-27](./specs/oracle/OracleGate/OracleGate_valid_state_pending_order.spec#L25-L28) `unregisteredCurrencyHoldsNoPendingPrint`<br>A currency the gate never registered holds no print waiting to go live. | <a href="./confs/oracle/OracleGate/valid_state_pending_order.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-28](./specs/oracle/OracleGate/OracleGate_valid_state_fixed_clocks.spec#L8-L15) `pendingDeadlineWithinTheLongestAgeAndOneDelayOfItsSignature`<br>A print waiting to go live is due at most the longest print age and one delay after its signed time. | <a href="./confs/oracle/OracleGate/valid_state_fixed_clocks.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [OG-VS-29](./specs/oracle/OracleGate/OracleGate_valid_state_pending_row_run.spec#L14-L15) `pendingPrintSignedByItsDeadlineAboveTheFloor`<br>A waiting print is signed by its deadline, and that deadline is at or above the minimum block time. | <a href="./confs/oracle/OracleGate/valid_state_pending_row.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-30](./specs/oracle/OracleGate/OracleGate_valid_state_pending_row_run.spec#L17-L18) `pendingChargeWithinTheSpentMovesOfItsWindow`<br>In its own window, a waiting print's charge is part of the moves spent in that window. | <a href="./confs/oracle/OracleGate/valid_state_pending_row.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-31](./specs/oracle/OracleGate/OracleGate_valid_state_pending_row_run.spec#L20-L21) `pendingChargeClearWhileNothingWaits`<br>While no print waits, the pending row holds no charge. | <a href="./confs/oracle/OracleGate/valid_state_pending_row.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-32](./specs/oracle/OracleGate/OracleGate_valid_state_pending_row_run.spec#L23-L24) `pendingChargeWindowNotAfterTheCurrentWindow`<br>A pending charge is never dated to a window ending after the current one. | <a href="./confs/oracle/OracleGate/valid_state_pending_row.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VS-33](./specs/oracle/OracleGate/OracleGate_valid_state.spec#L131-L137) `acceptedAndPendingRatesInsideTheAdmittedRange`<br>An accepted or a waiting rate, when set, lies strictly between the rate floor and the rate ceiling. | <a href="./confs/oracle/OracleGate/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Variable Transitions

| Properties | Status |
|---|---|
| [OG-VT-01](./specs/oracle/OracleGate/OracleGate_properties.spec#L14-L25) `vtOgAcceptedRateStaysPositive`<br>A registered currency's accepted rate never falls back to zero. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VT-02a](./specs/oracle/OracleGate/OracleGate_properties_fixed_activation.spec#L15-L32) `vtOgLiveRateMovesOnlyToAMaturedWaitingPrint`<br>The live rate moves only to a matured waiting print, through poke, a rebind or a reset. | <a href="./confs/oracle/OracleGate/properties_fixed_activation.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VT-03](./specs/oracle/OracleGate/OracleGate_properties.spec#L27-L41) `vtOgAcceptanceTimeNeverDecreases`<br>Every call leaves a currency's last acceptance time at or after its old value. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [OG-VT-04a](./specs/oracle/OracleGate/OracleGate_properties_fixed_activation.spec#L34-L53) `vtOgLiveClockMovesOnlyByARefreshOrAnActivation`<br>The live clock moves only by poke's refresh to the block time, or to a matured print's deadline. | <a href="./confs/oracle/OracleGate/properties_fixed_activation.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VT-05](./specs/oracle/OracleGate/OracleGate_properties.spec#L43-L56) `vtOgAcceptedPublicationNeverDecreases`<br>The signed time behind a currency's accepted rate never moves back. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [OG-VT-06a](./specs/oracle/OracleGate/OracleGate_properties_fixed_activation.spec#L55-L75) `vtOgLivePublicationMovesOnlyToTheJudgedOrTheActivatedPrint`<br>The live print's signed time moves only to poke's print or to a matured waiting print's. | <a href="./confs/oracle/OracleGate/properties_fixed_activation.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VT-07](./specs/oracle/OracleGate/OracleGate_properties.spec#L58-L71) `vtOgWindowEndNeverDecreases`<br>The end of a currency's move window never moves back. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VT-08](./specs/oracle/OracleGate/OracleGate_properties.spec#L73-L87) `vtOgWindowEndMovesOnlyOnceExpired`<br>A currency's move window is advanced only once it has expired. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VT-09](./specs/oracle/OracleGate/OracleGate_properties.spec#L89-L103) `vtOgAdvancedWindowEndsAfterNow`<br>When a call moves a currency's move window, the new window ends past the current block. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VT-10a](./specs/oracle/OracleGate/OracleGate_properties_fixed_spend.spec#L15-L30) `vtOgSpentMovesMoveOnlyThroughPokeARebindOrAReset`<br>Only poke, a rebind's refund or a reset changes the spent moves; any other change clears them. | <a href="./confs/oracle/OracleGate/properties_fixed_spend.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VT-11](./specs/oracle/OracleGate/OracleGate_properties.spec#L105-L121) `vtOgBandMovesOnlyThroughItsSetters`<br>A registered currency's band changes only by setting it or the guard. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VT-12](./specs/oracle/OracleGate/OracleGate_properties.spec#L123-L139) `vtOgMoveBudgetMovesOnlyThroughItsSetters`<br>A registered currency's move budget changes only by setting it or the guard. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VT-13](./specs/oracle/OracleGate/OracleGate_properties.spec#L141-L157) `vtOgObservationAgeMovesOnlyThroughItsSetters`<br>A registered currency's allowed age changes only by setting it or the guard. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VT-14](./specs/oracle/OracleGate/OracleGate_properties.spec#L159-L175) `vtOgMoveWindowMovesOnlyThroughItsSetters`<br>A registered currency's window length changes only by setting it or the guard. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VT-15](./specs/oracle/OracleGate/OracleGate_properties.spec#L177-L193) `vtOgStalenessAgeMovesOnlyThroughItsSetters`<br>A registered currency's staleness age changes only by setting it or the guard. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VT-16](./specs/oracle/OracleGate/OracleGate_properties.spec#L195-L212) `vtOgACurrencyIsRegisteredOnlyByRegisterCurrency`<br>Only registration marks a currency as registered. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VT-17](./specs/oracle/OracleGate/OracleGate_properties.spec#L214-L229) `vtOgAProofRequestIsBoundOnlyByBindProofRequest`<br>A currency's proof request is set or replaced only by binding one. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-VT-18](./specs/oracle/OracleGate/OracleGate_properties.spec#L231-L248) `vtOgACallBindsTheProofRequestOfOneCurrencyAtMost`<br>One call to the gate binds or replaces at most one proof request, for one currency at one OracleZk. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### State Transitions

| Properties | Status |
|---|---|
| [OG-ST-01](./specs/oracle/OracleGate/OracleGate_properties.spec#L252-L266) `stOgWindowAdvancesInWholeWindows`<br>A registered currency's move window moves only by whole multiples of the old window length. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-ST-02](./specs/oracle/OracleGate/OracleGate_properties.spec#L268-L282) `stOgAdvancedWindowEndsWithinOneWindowOfNow`<br>A call moving a registered currency's move window ends it at most one old window length after now. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-ST-03](./specs/oracle/OracleGate/OracleGate_properties.spec#L284-L298) `stOgAcceptanceStampsTheBlockTime`<br>An accepted price update stamps the currency's acceptance with the block time. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [OG-ST-03a](./specs/oracle/OracleGate/OracleGate_properties_fixed_activation.spec#L79-L96) `stOgALivePrintIsStampedWithTheBlockTimeOrItsDeadline`<br>A new live print is stamped with the block time, or with its deadline when it activates. | <a href="./confs/oracle/OracleGate/properties_fixed_activation.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-ST-04a](./specs/oracle/OracleGate/OracleGate_properties_fixed_activation.spec#L98-L116) `stOgALivePrintTakesTheJudgedOrTheWaitingRate`<br>A new live print takes the judged print's rate, or the waiting print's when that one activates. | <a href="./confs/oracle/OracleGate/properties_fixed_activation.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-ST-05](./specs/oracle/OracleGate/OracleGate_properties.spec#L300-L314) `stOgAcceptanceRecordsThePrintTime`<br>The signed time of an accepted price update is stored with the currency's rate. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [OG-ST-05a](./specs/oracle/OracleGate/OracleGate_properties_fixed_activation.spec#L118-L135) `stOgALivePrintRecordsTheJudgedOrTheWaitingTime`<br>A new live print records the judged print's signed time, or the waiting print's when it activates. | <a href="./confs/oracle/OracleGate/properties_fixed_activation.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-ST-06](./specs/oracle/OracleGate/OracleGate_properties.spec#L316-L331) `stOgRateMovesOnlyWithANewPrint`<br>A registered currency's rate changes only when a new price update is accepted. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [OG-ST-07a](./specs/oracle/OracleGate/OracleGate_properties_fixed_spend.spec#L34-L49) `stOgAChargedPrintStaysInsideTheMoveBudget`<br>A print charged to wait never overspends its window's move budget. | <a href="./confs/oracle/OracleGate/properties_fixed_spend.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-ST-08a](./specs/oracle/OracleGate/OracleGate_properties_fixed_spend.spec#L51-L64) `stOgSpentMovesGrowOnlyWithAChargedPrint`<br>The spent moves grow only with a print charged to wait, or a reset holding the window's budget. | <a href="./confs/oracle/OracleGate/properties_fixed_spend.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-ST-09](./specs/oracle/OracleGate/OracleGate_properties.spec#L333-L349) `stOgWindowAdvancedWithoutAnAcceptanceStartsUnspent`<br>If a registered currency's move window advances with no acceptance, its spent moves start at zero. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [OG-ST-09a](./specs/oracle/OracleGate/OracleGate_properties_fixed_spend.spec#L66-L81) `stOgAWindowAdvancedWithNoChargedPrintStartsUnspent`<br>A move window advanced with no print set to wait starts with nothing spent. | <a href="./confs/oracle/OracleGate/properties_fixed_spend.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-ST-10](./specs/oracle/OracleGate/OracleGate_properties.spec#L351-L367) `stOgLiveWindowKeepsItsSpentMovesWithoutAnAcceptance`<br>While a registered currency's move window is live, only an acceptance changes its spent moves. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [OG-ST-10a](./specs/oracle/OracleGate/OracleGate_properties_fixed_spend.spec#L83-L100) `stOgALiveWindowKeepsItsSpentMovesWhileNoPrintWaitsAnew`<br>Inside a live move window the spent moves change only with the waiting print. | <a href="./confs/oracle/OracleGate/properties_fixed_spend.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-ST-11](./specs/oracle/OracleGate/OracleGate_properties.spec#L369-L413) `stOgACallMovesOneCurrencyRowOnly`<br>A call moves the row of at most one currency of the gate. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### High Level

| Properties | Status |
|---|---|
| [OG-HL-01](./specs/oracle/OracleGate/OracleGate_properties.spec#L417-L428) `hlOgAcceptedPrintIsNewerThanTheLastAccepted`<br>The oracle accepts only price updates signed after the last accepted one. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [OG-HL-02](./specs/oracle/OracleGate/OracleGate_properties.spec#L430-L442) `hlOgAcceptedPrintWasSignedWithinThePrintAge`<br>★ The oracle rejects price updates older than the allowed age. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-03a](./specs/oracle/OracleGate/OracleGate_properties_fixed_activation.spec#L139-L153) `hlOgAnAcceptedPrintStaysInsideTheBandOfTheLiveRate`<br>The oracle accepts only price updates within the band around the rate it serves. | <a href="./confs/oracle/OracleGate/properties_fixed_activation.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-04a](./specs/oracle/OracleGate/OracleGate_properties_fixed_spend.spec#L104-L122) `hlOgAnAcceptanceSpendsItsMoveFromTheLiveRateLessTheRefund`<br>An acceptance adds its move from the live rate, rounded up, to a live window's spend less any refund. | <a href="./confs/oracle/OracleGate/properties_fixed_spend.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-05](./specs/oracle/OracleGate/OracleGate_properties.spec#L444-L456) `hlOgPokeReportsAcceptanceExactlyWhenItTakesANewPrint`<br>The oracle says accepted exactly for the price updates it takes as new. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [OG-HL-05a](./specs/oracle/OracleGate/OracleGate_properties_fixed_activation.spec#L155-L169) `hlOgPokeReportsAcceptanceExactlyWhenItRaisesTheFloor`<br>Poke reports an acceptance exactly when it raises the gate's ordering floor to the print's time. | <a href="./confs/oracle/OracleGate/properties_fixed_activation.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-06](./specs/oracle/OracleGate/OracleGate_properties.spec#L458-L492) `hlOgRejectedPrintChangesNothing`<br>A rejected price update leaves the currency's guard, rate, clocks, window and spend unchanged. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [OG-HL-06a](./specs/oracle/OracleGate/OracleGate_properties_fixed_activation.spec#L171-L203) `hlOgARejectedPrintChangesNothingButAnActivation`<br>A rejected price update changes nothing but the activation of a matured waiting print. | <a href="./confs/oracle/OracleGate/properties_fixed_activation.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-07](./specs/oracle/OracleGate/OracleGate_properties.spec#L494-L502) `hlOgRejectedPrintReportsNoRate`<br>The oracle reports a zero rate for a price update it rejects. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-08](./specs/oracle/OracleGate/OracleGate_properties.spec#L504-L514) `hlOgAcceptedPrintReportsItsRate`<br>The oracle reports an accepted price update's rate as the new rate. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-09](./specs/oracle/OracleGate/OracleGate_properties.spec#L516-L524) `hlOgPokeReportsNoReasonExactlyWhenItAccepts`<br>The oracle gives no rejection reason exactly when it accepts the price update. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-10a](./specs/oracle/OracleGate/OracleGate_properties_fixed_activation.spec#L205-L242) `hlOgAnAcceptedPrintSentAgainChangesNothingButAnActivation`<br>An accepted price update sent again changes nothing but the activation of a matured waiting print. | <a href="./confs/oracle/OracleGate/properties_fixed_activation.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-11](./specs/oracle/OracleGate/OracleGate_properties.spec#L526-L541) `hlOgSetGuardStoresTheLimits`<br>Setting the guard leaves the currency with exactly those limits. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-12](./specs/oracle/OracleGate/OracleGate_properties.spec#L543-L552) `hlOgSetBandBpsStoresTheBand`<br>Setting the band leaves the currency with exactly that band. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-13](./specs/oracle/OracleGate/OracleGate_properties.spec#L554-L563) `hlOgSetMoveBudgetBpsStoresTheBudget`<br>Setting the move budget leaves the currency with exactly that budget. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-14](./specs/oracle/OracleGate/OracleGate_properties.spec#L565-L574) `hlOgSetTauOStoresTheObservationAge`<br>Setting the allowed age leaves the currency with exactly that age. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-15](./specs/oracle/OracleGate/OracleGate_properties.spec#L576-L585) `hlOgSetTauMStoresTheMoveWindow`<br>Setting the window length leaves the currency with exactly that length. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-16](./specs/oracle/OracleGate/OracleGate_properties.spec#L587-L596) `hlOgSetTauStaleStoresTheStalenessAge`<br>Setting the staleness age leaves the currency with exactly that age. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-17](./specs/oracle/OracleGate/OracleGate_properties.spec#L598-L610) `hlOgRegisterCurrencyStoresTheGenesisRate`<br>Registering a currency stores the genesis rate given as its accepted rate. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-18](./specs/oracle/OracleGate/OracleGate_properties.spec#L612-L628) `hlOgRegisterCurrencyStoresTheLimits`<br>Registering a currency stores the limits given as its guard. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-19](./specs/oracle/OracleGate/OracleGate_properties.spec#L630-L642) `hlOgRegisterCurrencyStartsTheAcceptanceClockNow`<br>Registering a currency starts its acceptance clock at the current block. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-20](./specs/oracle/OracleGate/OracleGate_properties.spec#L644-L656) `hlOgRegisterCurrencyOpensOneWindowFromNow`<br>Registering a currency opens its first move window from now for one window length. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-21](./specs/oracle/OracleGate/OracleGate_properties.spec#L658-L670) `hlOgRegisterCurrencyStartsWithNothingSpent`<br>Registering a currency starts it with no moves spent in its first window. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-22](./specs/oracle/OracleGate/OracleGate_properties.spec#L672-L687) `hlOgBindProofRequestHandsTheRequestToItsOracleZk`<br>Binding a proof request stores its verifier and parameters hash under its id. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-23a](./specs/oracle/OracleGate/OracleGate_properties_fixed_activation.spec#L244-L279) `hlOgARebindActivatesAMaturedPrintAndDropsAWaitingOne`<br>A rebind keeps the guard and window, activates a matured waiting print, and drops one still waiting. | <a href="./confs/oracle/OracleGate/properties_fixed_activation.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-24a](./specs/oracle/OracleGate/OracleGate_properties_fixed_activation.spec#L281-L292) `hlOgIsStaleFollowsTheLiveAge`<br>A currency counts as stale once the rate it serves has been live longer than the staleness age. | <a href="./confs/oracle/OracleGate/properties_fixed_activation.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-25](./specs/oracle/OracleGate/OracleGate_properties.spec#L689-L708) `hlOgAPrintSignedBeforeRegistrationIsAcceptedWithinTheAge`<br>Right after registration, an earlier update at the genesis rate within the allowed age is accepted. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-26](./specs/oracle/OracleGate/OracleGate_properties.spec#L1285-L1295) `hlOgAnUnregisteredCurrencyReadsAsStale`<br>For an unregistered currency, the staleness check always answers stale. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [OG-HL-27](./specs/oracle/OracleGate/OracleGate_properties_budget_retune.spec#L14-L28) `hlOgAMoveBudgetRetuneNeverBlocksAnUnchangedPrint`<br>After a move budget retune, poke never turns down a print at the accepted rate for the budget. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> [Issue #18](#issue-audit-18) |
| [OG-HL-27a](./specs/oracle/OracleGate/OracleGate_properties_budget_live_rate.spec#L14-L29) `hlOgAMoveBudgetRetuneNeverBlocksAPrintAtTheLiveRate`<br>Right after a move budget retune, same block, poke never refuses a live-rate print for the budget. | <a href="./confs/oracle/OracleGate/properties_budget_live_rate.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-HL-28](./specs/oracle/OracleGate/OracleGate_properties_fresh_window_budget.spec#L14-L29) `hlOgAnInBandPrintInAFreshWindowIsNeverRefusedForTheBudget`<br>In a fresh window poke never refuses an in-band print for the move budget. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> [Issue #19](#issue-audit-19) |
| [OG-HL-28a](./specs/oracle/OracleGate/OracleGate_properties_fresh_window_budget_under_the_law.spec#L14-L32) `hlOgAnInBandPrintInAFreshWindowIsNeverRefusedForTheBudgetUnderTheSettersLaw`<br>In a fresh window, with the band within the move budget, poke never refuses an in-band print for the budget. | <a href="./confs/oracle/OracleGate/properties_fresh_window_budget_under_the_law.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Reachability

| Properties | Status |
|---|---|
| [OG-RC-01](./specs/oracle/OracleGate/OracleGate_properties.spec#L712-L724) `rcOgPokeCanAcceptAPrintThatMovesTheRate`<br>Anyone can have a rate-moving price update accepted for a registered currency. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RC-02](./specs/oracle/OracleGate/OracleGate_properties.spec#L726-L734) `rcOgPokeCanRejectAMissingPrint`<br>The oracle can turn a request down because no price update exists yet. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RC-03](./specs/oracle/OracleGate/OracleGate_properties.spec#L736-L744) `rcOgPokeCanRejectAnAlreadyAcceptedPrint`<br>The oracle can turn down a price update it has already accepted. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RC-04](./specs/oracle/OracleGate/OracleGate_properties.spec#L746-L754) `rcOgPokeCanRejectAStalePublication`<br>The oracle can turn down a price update older than the allowed age. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RC-05](./specs/oracle/OracleGate/OracleGate_properties.spec#L756-L764) `rcOgPokeCanRejectAPrintOutsideTheBand`<br>The oracle can turn down a price update outside the band. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RC-06](./specs/oracle/OracleGate/OracleGate_properties.spec#L766-L774) `rcOgPokeCanRejectAPrintPastTheMoveBudget`<br>The oracle can turn down a price update whose move would overspend the budget. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RC-08](./specs/oracle/OracleGate/OracleGate_properties.spec#L776-L786) `rcOgACallerWithoutGovernanceCanPokeInAPrint`<br>Even a caller the governance refuses can get a price update accepted. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RC-09](./specs/oracle/OracleGate/OracleGate_properties.spec#L788-L800) `rcOgARetuneCanAdvanceAnExpiredWindow`<br>The governance can retune a currency whose move window has expired, which advances the window. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RC-10](./specs/oracle/OracleGate/OracleGate_properties.spec#L802-L814) `rcOgAnAcceptanceCanAdvanceAnExpiredWindow`<br>Anyone can get a price update accepted that renews an expired move window. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RC-11](./specs/oracle/OracleGate/OracleGate_properties.spec#L816-L823) `rcOgTheAcceptedRateCanGoStale`<br>A registered currency's rate can be read as stale. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RC-12](./specs/oracle/OracleGate/OracleGate_properties.spec#L825-L840) `rcOgAPrintPastTheBudgetCanBeAcceptedInALaterWindow`<br>A price update refused for the budget can pass once its window has expired. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RC-13](./specs/oracle/OracleGate/OracleGate_properties_band_retune.spec#L12-L28) `rcOgARetuneCanLetAPrintOutsideTheBandIn`<br>A print turned down as outside the band can be accepted by a later poke once a retune widens it. | <a href="./confs/oracle/OracleGate/properties_band_retune.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RC-16](./specs/oracle/OracleGate/OracleGate_properties_band_cap.spec#L12-L33) `rcOgAPrintPastTheBandCapCanBeAcceptedAfterARetune`<br>A print more than BAND_BPS_MAX from the served rate can be accepted by a later poke after a retune. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/oracle/OracleGate/properties_band_cap.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> [Issue #5](#issue-audit-5) |
| [OG-RC-17](./specs/oracle/OracleGate/OracleGate_valid_state_band_within_budget.spec#L19-L28) `rcOgAnInBandPrintCanBeRefusedForTheBudgetInAFreshWindow`<br>A print can be refused for the move budget in a fresh window. | <a href="./confs/oracle/OracleGate/valid_state_band_within_budget.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RC-19](./specs/oracle/OracleGate/OracleGate_properties_families.spec#L35-L49) `rcOgAnAllowedCallerCanBindAProofRequest`<br>A caller the governance allows can bind a proof request for the registered currency. | <a href="./confs/oracle/OracleGate/properties_families.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RC-20](./specs/oracle/OracleGate/OracleGate_properties_reset_anchor_fixed.spec#L16-L33) `rcOgAResetCanServeAProvenPrintPastTheBandCapWithTheCurrencyFresh`<br>The Curator's reset can have the gate serve, fresh, a proven print past its served rate's band cap. | <a href="./confs/oracle/OracleGate/properties_reset_anchor_fixed.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Reverts

| Properties | Status |
|---|---|
| [OG-RV-01](./specs/oracle/OracleGate/OracleGate_properties.spec#L844-L856) `rvOgRegisterCurrencyRefusesTheZeroId`<br>Registering a currency fails for the zero id. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-02](./specs/oracle/OracleGate/OracleGate_properties.spec#L858-L871) `rvOgRegisterCurrencyRefusesARegisteredCurrency`<br>Registering an already registered currency fails. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-03](./specs/oracle/OracleGate/OracleGate_properties.spec#L873-L885) `rvOgRegisterCurrencyRefusesABadGenesisRate`<br>Registration refuses a genesis rate at or below the rate floor or at or above the rate ceiling. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [OG-RV-04](./specs/oracle/OracleGate/OracleGate_properties.spec#L887-L900) `rvOgRegisterCurrencyRefusesLimitsOutsideTheCaps`<br>Registration refuses limits out of range, or a staleness age at or below the allowed age. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-05](./specs/oracle/OracleGate/OracleGate_properties.spec#L902-L913) `rvOgBindProofRequestRefusesAnUnregisteredCurrency`<br>Binding a proof request fails for a currency that is not registered. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-06](./specs/oracle/OracleGate/OracleGate_properties.spec#L915-L926) `rvOgPokeRefusesAnUnregisteredCurrency`<br>A price update for an unregistered currency fails. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-07](./specs/oracle/OracleGate/OracleGate_properties.spec#L928-L936) `rvOgPokeOfTheCurrencyAlwaysAnswers`<br>While OracleZk holds no future-dated update, a request for a registered currency never fails. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-08](./specs/oracle/OracleGate/OracleGate_properties.spec#L938-L949) `rvOgSetGuardRefusesAnUnregisteredCurrency`<br>Setting the guard of an unregistered currency fails. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-10](./specs/oracle/OracleGate/OracleGate_properties.spec#L992-L1003) `rvOgSetBandBpsRefusesAnUnregisteredCurrency`<br>Setting the band of an unregistered currency fails. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-11](./specs/oracle/OracleGate/OracleGate_properties.spec#L1005-L1018) `rvOgSetBandBpsRevertsIffRefusedOrOutsideTheCaps`<br>Setting a registered currency's band fails exactly for a refused caller or a band out of range. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [OG-RV-11a](./specs/oracle/OracleGate/OracleGate_properties_fixed_band_check.spec#L14-L28) `rvOgSetBandBpsRevertsIffRefusedOutsideTheCapsOrAboveTheBudget`<br>Setting a band fails exactly for a refused caller, a band out of range or a band above the budget. | <a href="./confs/oracle/OracleGate/properties_fixed_band_check.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-12](./specs/oracle/OracleGate/OracleGate_properties.spec#L1020-L1031) `rvOgSetMoveBudgetBpsRefusesAnUnregisteredCurrency`<br>Setting the move budget of an unregistered currency fails. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-13](./specs/oracle/OracleGate/OracleGate_properties.spec#L1033-L1046) `rvOgSetMoveBudgetBpsRevertsIffRefusedOrOutsideTheCaps`<br>Setting a registered currency's budget fails exactly for a refused caller or a budget out of range. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [OG-RV-13a](./specs/oracle/OracleGate/OracleGate_properties_fixed_band_check.spec#L30-L44) `rvOgSetMoveBudgetBpsRevertsIffRefusedOutsideTheCapsOrBelowTheBand`<br>Setting a budget fails exactly for a refused caller, a budget out of range or one below the band. | <a href="./confs/oracle/OracleGate/properties_fixed_band_check.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-14](./specs/oracle/OracleGate/OracleGate_properties.spec#L1048-L1059) `rvOgSetTauORefusesAnUnregisteredCurrency`<br>Setting the allowed age of an unregistered currency fails. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-16](./specs/oracle/OracleGate/OracleGate_properties.spec#L1102-L1113) `rvOgSetTauMRefusesAnUnregisteredCurrency`<br>Setting the window length of an unregistered currency fails. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-18](./specs/oracle/OracleGate/OracleGate_properties.spec#L1156-L1167) `rvOgSetTauStaleRefusesAnUnregisteredCurrency`<br>Setting the staleness age of an unregistered currency fails. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-20](./specs/oracle/OracleGate/OracleGate_properties.spec#L1210-L1218) `rvOgIsStaleOfTheCurrencyAlwaysAnswers`<br>The gate always answers whether a registered currency's rate is stale. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-21](./specs/oracle/OracleGate/OracleGate_properties.spec#L951-L961) `rvOgSetGuardRefusesACallerTheGovernanceDoesNotAllow`<br>Setting a registered currency's guard fails for a caller the governance refuses. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-22](./specs/oracle/OracleGate/OracleGate_properties.spec#L963-L974) `rvOgSetGuardRefusesLimitsOutsideTheCaps`<br>Setting a registered currency's guard fails for limits past the caps. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-23](./specs/oracle/OracleGate/OracleGate_properties.spec#L976-L990) `rvOgSetGuardAdmitsAnAllowedCallerWithinTheCaps`<br>With its window length in range, an allowed guard change within the caps goes through. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [OG-RV-23a](./specs/oracle/OracleGate/OracleGate_properties_fixed_band_check.spec#L46-L61) `rvOgSetGuardAdmitsAnAllowedCallerWithinTheCapsAndTheBudget`<br>With its band within its budget, an allowed guard change within the caps goes through. | <a href="./confs/oracle/OracleGate/properties_fixed_band_check.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-24](./specs/oracle/OracleGate/OracleGate_properties.spec#L1061-L1071) `rvOgSetTauORefusesACallerTheGovernanceDoesNotAllow`<br>Setting a registered currency's allowed age fails for a caller the governance refuses. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-25](./specs/oracle/OracleGate/OracleGate_properties.spec#L1073-L1088) `rvOgSetTauOBelowTheStalenessAgeRefusesIffOutOfRangeForAnAllowedCaller`<br>For a permitted caller, an allowed age below the staleness age fails exactly when out of range. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [OG-RV-26](./specs/oracle/OracleGate/OracleGate_properties.spec#L1090-L1100) `rvOgSetTauORefusesAnAgeAtOrAboveTheStalenessAge`<br>Setting a registered currency's allowed age at or above its staleness age fails. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-27](./specs/oracle/OracleGate/OracleGate_properties.spec#L1115-L1125) `rvOgSetTauMRefusesACallerTheGovernanceDoesNotAllow`<br>Setting a registered currency's window length fails for a caller the governance refuses. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-28](./specs/oracle/OracleGate/OracleGate_properties.spec#L1127-L1138) `rvOgSetTauMRefusesAWindowOutsideTheCaps`<br>Setting a registered currency's window length out of range fails. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-29](./specs/oracle/OracleGate/OracleGate_properties.spec#L1140-L1154) `rvOgSetTauMAdmitsAnAllowedCallerWithinTheCaps`<br>With its stored window length in range, an allowed in-range window change goes through. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [OG-RV-30](./specs/oracle/OracleGate/OracleGate_properties.spec#L1169-L1179) `rvOgSetTauStaleRefusesACallerTheGovernanceDoesNotAllow`<br>Setting a registered currency's staleness age fails for a caller the governance refuses. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-RV-31](./specs/oracle/OracleGate/OracleGate_properties.spec#L1181-L1196) `rvOgSetTauStaleAboveThePrintAgeRefusesIffOutOfRangeForAnAllowedCaller`<br>For a permitted caller, a staleness age above the allowed age fails exactly when out of range. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [OG-RV-32](./specs/oracle/OracleGate/OracleGate_properties.spec#L1198-L1208) `rvOgSetTauStaleRefusesAnAgeAtOrBelowThePrintAge`<br>Setting a registered currency's staleness age at or below its allowed age fails. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Access Control

| Properties | Status |
|---|---|
| [OG-AC-01](./specs/oracle/OracleGate/OracleGate_properties.spec#L1222-L1237) `acOgOnlyTheGovernanceBindsAProofRequest`<br>A proof request reaches OracleZk only through a call the governance allows. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-AC-02](./specs/oracle/OracleGate/OracleGate_properties.spec#L1239-L1263) `acOgOnlyTheGovernanceRetunesTheGuard`<br>No call the governance refuses can change a currency's guard. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-AC-03](./specs/oracle/OracleGate/OracleGate_properties.spec#L1265-L1281) `acOgOnlyTheGovernanceRegistersACurrency`<br>A currency can be registered only through a call the governance permits. | <a href="./confs/oracle/OracleGate/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OG-AC-04](./specs/oracle/OracleGate/OracleGate_properties_families.spec#L17-L31) `acOgACallTheGovernanceRefusesCompletesOnlyAtPoke`<br>A call the governance refuses completes only at poke, the gate's one external function open to all. | <a href="./confs/oracle/OracleGate/properties_families.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

### OracleGate_LinkedOracleZk

- **Scope**
  - publishRate always reverting at its provider check
  - registerProofRequest runs only through the gate's bind
- **Models**
  - ReclaimProofUtils readers, prefix checks, rate parser free
- **Premises**
  - Gate and OracleZk separate
  - Followed currency id nonzero
- **Bounds**
  - publishRate strings hashed up to 1024 bytes (unmeasured)
  - Loops up to 4 iterations

#### Valid State

| Properties | Status |
|---|---|
| [GZ-VS-01](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L8-L11) `acceptedPublicationNotAheadOfLatestPrint`<br>The gate's accepted rate is never newer than the latest rate its OracleZk holds for the currency. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [GZ-VS-01a](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state_fixed_clocks.spec#L19-L27) `acceptedAndWaitingPrintsNotAheadOfTheStoredPrint`<br>While OracleZk holds a print, the gate's live and waiting prints are never newer than it. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state_fixed_clocks.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-02](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L18-L19) `registeredBandAtLeastMinimum`<br>A registered currency's band is never below the smallest band the gate allows. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-03](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L21-L22) `registeredBandAtMostMaximum`<br>A registered currency's band never exceeds the widest band the gate allows. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-04](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L24-L25) `registeredMoveBudgetAtLeastMinimum`<br>A registered currency's move budget per window is never below the smallest budget the gate allows. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-05](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L27-L28) `registeredMoveBudgetAtMostMaximum`<br>A registered currency's move budget per window never exceeds the largest budget the gate allows. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-06](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L30-L31) `registeredObservationAgeAtLeastMinimum`<br>A registered currency's allowed age is never below the shortest age the gate allows. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-07](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L33-L34) `registeredObservationAgeAtMostMaximum`<br>A registered currency's allowed age never exceeds the longest age the gate allows. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-08](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L36-L37) `registeredMoveWindowAtLeastMinimum`<br>A registered currency's move window is never shorter than the shortest window the gate allows. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-09](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L39-L40) `registeredMoveWindowAtMostMaximum`<br>A registered currency's move window is never longer than the longest window the gate allows. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-10](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L42-L43) `registeredStalenessAgeAtLeastMinimum`<br>A registered currency's staleness age is never below the shortest age the gate allows. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-11](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L45-L46) `registeredStalenessAgeAtMostMaximum`<br>A registered currency's staleness age never exceeds the longest age the gate allows. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-12](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L48-L49) `registeredStalenessAgeExceedsObservationAge`<br>A registered currency's staleness age is always longer than its allowed age. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-13](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L51-L52) `startedWindowImpliesPositiveRate`<br>A currency whose move window has started has a positive accepted rate. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-14](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L54-L55) `acceptanceNotAfterNow`<br>The gate never records an acceptance later than the current block. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-15](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L57-L58) `registeredAcceptanceAboveEnvFloor`<br>A registered currency's last acceptance is never earlier than the assumed earliest block time. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-16](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L60-L61) `acceptedPublicationNotAfterAcceptance`<br>The signed time behind the accepted rate is never later than the acceptance itself. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-17](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L63-L64) `acceptedPrintObservedWithinLongestAgeOfAcceptance`<br>A price update is accepted no later than the gate's longest allowed age after its signed time. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [GZ-VS-18a](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state_fixed_clocks.spec#L11-L12) `registeredAcceptanceBeforeWindowEndUnlessTheWindowEnded`<br>A registered currency's live rate went live before its move window ends, unless that window has ended. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state_fixed_clocks.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-19](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L66-L67) `registeredWindowEndWithinLongestWindowOfNow`<br>A registered currency's move window ends at most the longest window the gate allows after now. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-20](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L69-L70) `spentMoveBudgetAtMostLargestBudget`<br>The moves spent in a window never exceed the largest move budget the gate allows. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-21](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L72-L73) `spentMoveBudgetImpliesAnAcceptedPrint`<br>A window's moves are spent only after a price update has been accepted. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [GZ-VS-28](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state.spec#L13-L16) `boundRequestOnlyForRegisteredCurrency`<br>A currency whose proof request OracleZk holds bound is a currency the gate has registered. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-29](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state_fixed_clocks.spec#L8-L9) `pendingDeadlineWithinTheLongestAgeAndOneDelayOfItsSignature`<br>A print waiting to go live is due at most the longest print age and one delay after its signed time. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state_fixed_clocks.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-VS-30](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_valid_state_fixed_clocks.spec#L14-L17) `pendingPrintSignedAfterTheLiveOneAcrossOracleZk`<br>A print waiting to go live was signed after the print behind the live rate. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/valid_state_fixed_clocks.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Variable Transitions

| Properties | Status |
|---|---|
| [GZ-VT-01](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties.spec#L8-L28) `vtGzNoOracleZkDoorMovesTheGuard`<br>No OracleZk call moves the guard the gate keeps for a currency. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### High Level

| Properties | Status |
|---|---|
| [GZ-HL-01](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties.spec#L32-L43) `hlGzAPublicationStandsOnlyForACurrencyTheGateRegistered`<br>A publication goes through only for a currency the gate registered, or the gate rolls it back. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-HL-02](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_ordering_floor.spec#L43-L64) `hlGzAProofNewerThanTheAcceptedPrintIsNotRefusedAsNotNewer`<br>PublishRate never refuses as not newer a proof newer than the gate's accepted print. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties_ordering_floor.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> [Issue #26](#issue-audit-26) |
| [GZ-HL-02a](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_gate_floor.spec#L43-L66) `hlGzAProofOfTheCurrentEpochAboveTheGatesFloorIsPublished`<br>PublishRate takes any parsed, verified current-epoch proof signed after the floor, not post-dated. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties_gate_floor_loop1.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-HL-03](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_same_block.spec#L6-L16) `hlGzAnAcceptedPrintIsNotServedInItsOwnBlock`<br>A print the gate accepts is not the rate it serves in the same block. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties_same_block.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> [Issue #25](#issue-audit-25) |
| [GZ-HL-04](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_rebind.spec#L6-L18) `hlGzARebindRetiresThePrintOfTheOldRequest`<br>After a rebind to another parameters hash, poke never accepts the print proven under the old one. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties_rebind.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> [Issue #27](#issue-audit-27) |
| [GZ-HL-05](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_retired_epoch.spec#L6-L19) `hlGzARotationRetiresThePrintOfTheOldEpoch`<br>After the bound verifier rotates to a new epoch, poke never accepts a print published in the retired one. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties_retired_epoch.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Reachability

| Properties | Status |
|---|---|
| [GZ-RC-01](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties.spec#L47-L58) `rcGzPokeCanAcceptThePrintOracleZkHolds`<br>Anyone can have the gate accept the rate its OracleZk holds for the registered currency. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-RC-02](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties.spec#L60-L76) `rcGzANewCurrencyCanBeRegisteredAndBoundInOracleZk`<br>The governance can register a new currency and bind it through the gate to a new OracleZk verifier. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-RC-03](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties.spec#L78-L92) `rcGzABindThroughTheGateMovesTheRequestParametersInOracleZk`<br>The governance can give the registered currency new OracleZk request parameters through the gate. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-RC-04](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties.spec#L94-L104) `rcGzAProofCanBePublishedAtTheBoundCurrency`<br>A proof can be published through OracleZk at the currency the gate registered and bound. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-RC-05](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties.spec#L106-L113) `rcGzAPublicationStandsWhileTheGateRejectsItsPrint`<br>A publication goes through even when the gate rejects its rate. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-RC-06](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_ordering_floor.spec#L66-L86) `rcGzAProofNewerThanTheAcceptedPrintCanStillRevert`<br>A parsed proof newer than the gate's live accepted print can still make publishRate revert. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties_ordering_floor.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-RC-06a](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_gate_floor.spec#L68-L93) `rcGzAStoredPrintAboveTheGatesFloorCanBlockANewerProof`<br>A stored print above the gate's floor can make a newer proof of the current epoch revert. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [GZ-RC-06d](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_gate_floor_facts.spec#L43-L68) `rcGzANewerProofIsPublishedOverAStoredPrintAboveTheFloorUnderTheGatesFacts`<br>Under the gate's facts a proof past its floor can be published over a stored print no older than it. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties_gate_floor_facts_loop1.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-RC-07](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_same_block.spec#L18-L27) `rcGzAPrintCanBeServedInItsOwnBlock`<br>A print published in a block can be served in that block. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties_same_block.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [GZ-RC-08](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_rebind.spec#L20-L32) `rcGzARebindCanLeaveThePrintOfTheOldRequestAcceptable`<br>After a rebind to another parameters hash, poke can accept the print proven under the old one. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties_rebind.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [GZ-RC-09](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_gate_floor_facts.spec#L70-L93) `rcGzAParsedProofOfTheCurrentEpochAboveTheFloorIsPublishedUnderTheGatesFacts`<br>Under the gate's facts a parsed proof of the current epoch above its floor can be published. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties_gate_floor_facts_loop1.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-RC-10](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_retired_epoch_reach.spec#L8-L17) `rcGzPokeCanAcceptUnderTheStubVerifier`<br>With the scene's stub bound as the verifier, poke can accept a print. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties_retired_epoch_reach.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GZ-RC-11](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_retired_epoch_reach.spec#L19-L31) `rcGzARotationLeavesAPokeThatReturnsRefusing`<br>After the bound verifier rotates to a new epoch, poke can return and refuse the print it holds. | <a href="./confs/oracle/OracleGate_LinkedOracleZk/properties_retired_epoch_reach.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |

### OracleZk

- **Scope**
  - publishRate always reverting at its provider check
- **Models**
  - ReclaimProofUtils readers, prefix checks, rate parser free
  - OracleGate model: free verdict
  - OracleGate model: no unregistered-currency refusal
- **Premises**
  - Gate apart from OracleZk
  - Followed currency id nonzero
- **Bounds**
  - publishRate strings hashed up to 1024 bytes (unmeasured)
  - Loops up to 4 iterations

#### Valid State

| Properties | Status |
|---|---|
| [OZ-VS-01](./specs/oracle/OracleZk/OracleZk_valid_state.spec#L6-L9) `printWithARateCarriesItsSignedTime`<br>A currency's stored rate never lacks the signed time it was published at. | <a href="./confs/oracle/OracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-VS-02](./specs/oracle/OracleZk/OracleZk_valid_state.spec#L11-L14) `boundRequestCarriesAParametersHash`<br>A currency's bound proof request always names the hash of the parameters a proof must sign. | <a href="./confs/oracle/OracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-VS-03](./specs/oracle/OracleZk/OracleZk_valid_state.spec#L16-L19) `boundRequestVerifierHasCode`<br>A currency's bound proof request always names a verifier that holds code. | <a href="./confs/oracle/OracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-VS-04](./specs/oracle/OracleZk/OracleZk_valid_state.spec#L21-L24) `reentrancyGuardRestsNotEntered`<br>The reentrancy guard of OracleZk rests open between calls. | <a href="./confs/oracle/OracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-VS-05](./specs/oracle/OracleZk/OracleZk_valid_state.spec#L26-L29) `printNotStampedAfterNow`<br>A currency's stored rate is never dated after the current block. | <a href="./confs/oracle/OracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-VS-07](./specs/oracle/OracleZk/OracleZk_valid_state.spec#L31-L39) `unboundRequestCarriesNoParametersHash`<br>A currency without a bound verifier carries no parameters hash. | <a href="./confs/oracle/OracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-VS-08](./specs/oracle/OracleZk/OracleZk_valid_state.spec#L41-L45) `printEpochNotAfterTheVerifiersCurrentEpoch`<br>A currency's stored print is never signed in an epoch after its verifier's current one. | <a href="./confs/oracle/OracleZk/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Variable Transitions

| Properties | Status |
|---|---|
| [OZ-VT-01](./specs/oracle/OracleZk/OracleZk_properties.spec#L9-L35) `vtOzProofRequestMovesOnlyThroughRegisterProofRequest`<br>A currency's bound proof request changes only by registering one. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-VT-02](./specs/oracle/OracleZk/OracleZk_properties.spec#L37-L51) `vtOzPrintsMoveForward`<br>A currency's stored rate is only ever replaced by one signed strictly later. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [OZ-VT-02a](./specs/oracle/OracleZk/OracleZk_properties_fixed_floor.spec#L9-L29) `vtOzAPrintIsRewrittenOnlyAboveTheGatesFloorOrClearedByARebind`<br>A currency's stored print is rewritten only above the gate's floor, or cleared by a rebind. | <a href="./confs/oracle/OracleZk/properties_fixed_floor.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-VT-03](./specs/oracle/OracleZk/OracleZk_properties.spec#L53-L74) `vtOzUrlPrefixBytesMoveOnlyThroughRegisterProofRequest`<br>A currency's bound URL prefix changes only by registering a proof request. | <a href="./confs/oracle/OracleZk/properties_prefix_precise.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### High Level

| Properties | Status |
|---|---|
| [OZ-HL-01](./specs/oracle/OracleZk/OracleZk_properties.spec#L78-L89) `hlOzAPublicationStandsOnlyWithTheGatesPoke`<br>★ A successful publication asks OracleGate for an update exactly once for its currency. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Unit Tests

| Properties | Status |
|---|---|
| [OZ-UT-01](./specs/oracle/OracleZk/OracleZk_properties.spec#L93-L102) `utOzRegisterProofRequestStoresTheVerifier`<br>Registering a proof request binds the given verifier to its currency. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-UT-02](./specs/oracle/OracleZk/OracleZk_properties.spec#L104-L114) `utOzRegisterProofRequestStoresTheParametersHash`<br>Registering a proof request binds the given parameters hash to its currency. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-UT-03](./specs/oracle/OracleZk/OracleZk_properties.spec#L116-L127) `utOzRegisterProofRequestStoresAPrefixOfTheGivenLength`<br>Registering a proof request stores a trusted URL prefix as long as the given one. | <a href="./confs/oracle/OracleZk/properties_prefix_precise.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-UT-04](./specs/oracle/OracleZk/OracleZk_properties.spec#L129-L145) `utOzRegisterProofRequestKeepsEveryOtherCurrencysVerifier`<br>Registering a proof request keeps every other currency's verifier. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-UT-05](./specs/oracle/OracleZk/OracleZk_properties.spec#L147-L163) `utOzRegisterProofRequestKeepsEveryOtherCurrencysParametersHash`<br>Registering a proof request keeps every other currency's parameters hash. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-UT-06](./specs/oracle/OracleZk/OracleZk_properties.spec#L165-L183) `utOzRegisterProofRequestKeepsEveryOtherCurrencysPrefixLength`<br>Registering a proof request keeps every other currency's URL prefix length. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-UT-07](./specs/oracle/OracleZk/OracleZk_properties.spec#L185-L192) `utOzPublishRateStoresTheParsedRate`<br>Publishing stores, for its currency, the rate the parser read from the proof. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-UT-08](./specs/oracle/OracleZk/OracleZk_decoded_properties.spec#L12-L22) `utOzPublishRateStoresTheProofsSignedTime`<br>PublishRate records the proof's signing time as its currency's print time. | <a href="./confs/oracle/OracleZk/decoded_properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-UT-09](./specs/oracle/OracleZk/OracleZk_prefix_bytes.spec#L12-L26) `utOzRegisterProofRequestStoresThePrefixBytesItIsGiven`<br>Registering a proof request stores the given trusted URL prefix's bytes for its currency. | <a href="./confs/oracle/OracleZk/properties_prefix_precise.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-UT-10](./specs/oracle/OracleZk/OracleZk_properties.spec#L194-L211) `utOzRegisterProofRequestKeepsEveryOtherCurrencysPrefixBytes`<br>Registering a proof request keeps the bytes of every other currency's URL prefix. | <a href="./confs/oracle/OracleZk/properties_prefix_precise.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-UT-11](./specs/oracle/OracleZk/OracleZk_properties.spec#L213-L224) `utOzLatestPrintReportsTheStoredRate`<br>The latest-rate read returns the stored rate under the verifier's current epoch, else zero. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [OZ-UT-12](./specs/oracle/OracleZk/OracleZk_properties.spec#L226-L240) `utOzLatestPrintReportsTheStoredSignedTime`<br>The latest-rate read returns a print's signed time under the verifier's current epoch, else zero. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [OZ-UT-13](./specs/oracle/OracleZk/OracleZk_properties.spec#L242-L250) `utOzProofRequestsReportsTheStoredVerifier`<br>Reading a currency's proof request returns the verifier it names. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-UT-14](./specs/oracle/OracleZk/OracleZk_properties.spec#L252-L260) `utOzProofRequestsReportsTheStoredParametersHash`<br>Reading a currency's proof request returns the parameters hash it carries. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-UT-15](./specs/oracle/OracleZk/OracleZk_properties.spec#L427-L443) `utOzRegisterProofRequestKeepsEveryStoredPrint`<br>Registering a proof request keeps every currency's stored rate, its own included. | <a href="./confs/oracle/OracleZk/properties_rebind_keeps_print.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [OZ-UT-15a](./specs/oracle/OracleZk/OracleZk_properties_fixed_floor.spec#L33-L50) `utOzRegisterProofRequestClearsItsOwnPrintAndKeepsTheOthers`<br>Registering a proof request clears its own currency's stored print and keeps every other one. | <a href="./confs/oracle/OracleZk/properties_fixed_floor.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Reachability

| Properties | Status |
|---|---|
| [OZ-RC-01](./specs/oracle/OracleZk/OracleZk_properties.spec#L264-L275) `rcOzTheGateCanRebindTheVerifier`<br>A currency's proof request can be rebound by OracleGate to another verifier. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-RC-02](./specs/oracle/OracleZk/OracleZk_properties.spec#L277-L288) `rcOzTheGateCanRebindTheRequestParameters`<br>A currency's proof request can be rebound by OracleGate to other request parameters. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-RC-04](./specs/oracle/OracleZk/OracleZk_properties_claim_epoch.spec#L37-L46) `rcOzPublishRateCanStoreAPrintOfAnotherEpoch`<br>PublishRate can store a print from a claim of another epoch than its verifier's current one. | <a href="./confs/oracle/OracleZk/properties_claim_epoch.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |

#### Reverts

| Properties | Status |
|---|---|
| [OZ-RV-02](./specs/oracle/OracleZk/OracleZk_properties.spec#L330-L344) `rvOzPublishRateRefusesAProviderNotAsLongAsHttp`<br>Publishing refuses a proof whose provider name is not four bytes long, the length of http. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-RV-03](./specs/oracle/OracleZk/OracleZk_properties.spec#L346-L360) `rvOzRegisterProofRequestRefusesUnlessItChecksTheUrlPrefix`<br>Registering a proof request binds it only after checking the trusted URL prefix once. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-RV-04](./specs/oracle/OracleZk/OracleZk_properties.spec#L292-L304) `rvOzRegisterProofRequestRefusesACallerOtherThanTheGate`<br>Registering a proof request fails for any caller but OracleGate. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-RV-05](./specs/oracle/OracleZk/OracleZk_properties.spec#L306-L328) `rvOzRegisterProofRequestFromTheGateRefusesIffABadRequest`<br>A proof request from OracleGate fails exactly for a codeless verifier, zero hash or refused prefix. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-RV-06](./specs/oracle/OracleZk/OracleZk_decoded_properties.spec#L26-L37) `rvOzPublishRateRefusesAProviderOtherThanHttp`<br>PublishRate refuses a proof whose provider is not http. | <a href="./confs/oracle/OracleZk/decoded_properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-RV-07](./specs/oracle/OracleZk/OracleZk_decoded_properties.spec#L39-L50) `rvOzPublishRateRefusesParametersOtherThanTheBoundOnes`<br>PublishRate refuses a proof whose parameters do not hash to the currency's bound parameters hash. | <a href="./confs/oracle/OracleZk/decoded_properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-RV-08](./specs/oracle/OracleZk/OracleZk_properties.spec#L362-L374) `rvOzPublishRateRefusesAUrlOutsideTheTrustedPrefix`<br>Publishing refuses a proof whose URL fails the trusted prefix check. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-RV-09](./specs/oracle/OracleZk/OracleZk_decoded_properties.spec#L52-L64) `rvOzPublishRateRefusesAStampNotNewerThanThePrint`<br>PublishRate refuses a proof signed at zero, after the current block, or at or before the last print. | <a href="./confs/oracle/OracleZk/decoded_properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [OZ-RV-09a](./specs/oracle/OracleZk/OracleZk_properties_fixed_publish.spec#L45-L59) `rvOzPublishRateRefusesAStampNotAfterTheGatesFloor`<br>PublishRate refuses a proof signed at zero, after the current block, or not after the gate's floor. | <a href="./confs/oracle/OracleZk/properties_fixed_publish.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-RV-10](./specs/oracle/OracleZk/OracleZk_properties.spec#L376-L388) `rvOzPublishRateRefusesAProofWithoutARate`<br>Publishing refuses a proof whose rate field reads empty. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-RV-11](./specs/oracle/OracleZk/OracleZk_properties.spec#L390-L402) `rvOzPublishRateRefusesAProofTheVerifierDoesNotAccept`<br>Publishing refuses a proof the verifier does not accept. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-RV-12](./specs/oracle/OracleZk/OracleZk_properties_publish_provenance.spec#L45-L77) `rvOzPublishRateRefusesOnlyForItsProvenance`<br>Publishing turns a proof down only over where it came from, never over the value the parser returns. | <a href="./confs/oracle/OracleZk/properties_publish_provenance.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [OZ-RV-12a](./specs/oracle/OracleZk/OracleZk_properties_fixed_publish.spec#L61-L95) `rvOzPublishRateRefusesOnlyForItsProvenanceTheFloorOrTheEpoch`<br>Publishing refuses a proof only over its form, provenance, timestamp, the gate's floor or its epoch. | <a href="./confs/oracle/OracleZk/properties_fixed_publish.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [OZ-RV-14](./specs/oracle/OracleZk/OracleZk_properties_claim_epoch.spec#L22-L35) `rvOzPublishRateRefusesAClaimOfAnotherEpoch`<br>PublishRate refuses a proof whose claim names an epoch other than its verifier's current one. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <a href="./confs/oracle/OracleZk/properties_claim_epoch.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> [Issue #11](#issue-audit-11) |

#### Access Control

| Properties | Status |
|---|---|
| [OZ-AC-01](./specs/oracle/OracleZk/OracleZk_properties.spec#L406-L423) `acOzOnlyTheGateRebindsAProofRequest`<br>Only OracleGate can rebind a currency's proof request. | <a href="./confs/oracle/OracleZk/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

### ssAMMHook

- **Models**
  - StableSwap free but monotone, rounding breaks cut
  - Core model: 128-bit amounts, some refusals dropped
  - PoolManager model: no lock check, refusals
- **Premises**
  - Amplification below the factory's 1000000 cap
  - Hook as the factory leaves it
  - Parties distinct
  - Real-core facts assumed: float, watermarks, ceilings
  - Canonical PoolManager: price band, zero fee, ERC20 legs
  - Nonzero forwarded callers and keeper-named owners
- **Bounds**
  - Tokens fee-free, non-rebasing, never blocking
  - Balances within 128 bits, 18 decimals at most
  - Five holders per token at most
  - Three holders per claim id at most
  - Loops up to 4 iterations (one conf: 5)
  - StableSwap slice reserves at most 5 wei
  - StableSwap slice invariant at most 10

#### Valid State

| Properties | Status |
|---|---|
| [SS-VS-01](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L6-L14) `activeSharesSumToTheTotal`<br>Every owner's active shares, the locked minimum included, add up to the pool's active share total. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VS-02](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L16-L19) `pendingSharesSumToTheTotal`<br>Every owner's pending shares add up to the pool's pending share total. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VS-03](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L21-L36) `lockedRowIsHeldExactlyWhileThePoolHasShares`<br>The pool locks the minimum liquidity while it has active shares, and locks none otherwise. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VS-04](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L38-L51) `poolWithoutSharesHasNoPendingShares`<br>A pool with no active shares has no pending shares either. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VS-05](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L53-L66) `poolWithoutSharesHoldsNoCurrencyZero`<br>A pool with no active shares holds nothing of its first currency. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VS-06](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L68-L81) `poolWithoutSharesHoldsNoCurrencyOne`<br>A pool with no active shares holds nothing of its second currency. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VS-07](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L83-L97) `currencyZeroReserveIsBackedByTheHooksClaims`<br>The pool's claims at the PoolManager on its first currency cover its reserve of that currency. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VS-08](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L99-L113) `currencyOneReserveIsBackedByTheHooksClaims`<br>The pool's claims at the PoolManager on its second currency cover its reserve of that currency. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VS-09](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L115-L118) `pendingSharesCarryALock`<br>An owner has pending shares exactly while a commitment lock is recorded for that owner. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VS-10](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L120-L130) `currencyZeroScaleMatchesItsDecimals`<br>Once the pool is opened, its first currency's frozen scale is the one that currency's decimals give. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [SS-VS-11](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L132-L142) `currencyOneScaleMatchesItsDecimals`<br>Once the pool is open, its second currency's frozen scale is the one that currency's decimals give. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [SS-VS-12](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L144-L153) `boundCoreHasARecordedInitializer`<br>A hook bound to the protocol has a nonzero initializer on record. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [SS-VS-14](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L155-L158) `hookAmplificationIsPositive`<br>The hook was built with a positive amplification. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VS-15](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L160-L163) `poolWithSharesHoldsSomeCurrencyZero`<br>A pool with active shares holds some of its first currency. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VS-16](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L165-L168) `poolWithSharesHoldsSomeCurrencyOne`<br>A pool with active shares holds some of its second currency. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/valid_state.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VS-17](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound.spec#L23-L28) `unboundHookHoldsNoSharesNoPendingSharesNoRentDebtAndNoPendingRent`<br>An unbound stable pool hook holds no shares, no pending shares, no rent debt and no pending rent. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |

#### Variable Transitions

| Properties | Status |
|---|---|
| [SS-VT-01](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_variable_transitions.spec#L11-L24) `vtSsLockIsSetOnlyToOneCommitmentPeriodFromNow`<br>A commitment lock the stable pool sets always ends one commitment period after the call that set it. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/variable_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VT-02](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_variable_transitions.spec#L26-L39) `vtSsLockIsSetOnlyByAWithdrawalRequest`<br>The stable pool sets an owner's commitment lock only when that owner asks to withdraw. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/variable_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VT-03](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_variable_transitions.spec#L41-L55) `vtSsLockIsClearedOnlyByAPayout`<br>The stable pool clears an owner's commitment lock only when it pays that owner out. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/variable_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VT-04](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_variable_transitions.spec#L57-L68) `vtSsBankedRentFallsOnlyWhenSettled`<br>The rent an owner has banked with the stable pool falls only when that rent is settled. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/variable_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VT-06](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound.spec#L32-L43) `vtSsFirstScaleIsWrittenOnlyWhileThePoolIsUnset`<br>Once the stable pool is open, no call moves the scale frozen for its first currency. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VT-07](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound.spec#L45-L56) `vtSsSecondScaleIsWrittenOnlyWhileThePoolIsUnset`<br>Once the stable pool is open, no call moves the scale frozen for its second currency. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VT-08](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound.spec#L58-L69) `vtSsInitializerIsWrittenOnlyWhileThePoolIsUnset`<br>Once the stable pool is open, no call moves the address recorded as its initializer. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VT-09](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound.spec#L71-L81) `vtSsCoreIsWrittenOnlyWhileUnbound`<br>Once bound to the protocol, the stable pool's hook never changes the protocol it is bound to. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VT-10](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound.spec#L83-L94) `vtSsCurrencyIdIsWrittenOnlyWhileUnbound`<br>Once bound to the protocol, the stable pool's hook never changes the currency id it was bound to. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VT-11](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_variable_transitions.spec#L70-L83) `vtSsPoolManagerDeltaMovesOnlyInTheSwapCallback`<br>Only the swap callback moves the stable pool's delta at the PoolManager. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/variable_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VT-12](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_variable_transitions.spec#L85-L101) `vtSsOnlyASweepOrASwapMovesTheFirstCurrencyExcessClaims`<br>Only a sweep or a swap callback moves the pool's excess claims on its first currency. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/variable_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VT-13](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_variable_transitions.spec#L103-L119) `vtSsOnlyASweepOrASwapMovesTheSecondCurrencyExcessClaims`<br>Only a sweep or a swap callback moves the pool's excess claims on its second currency. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/variable_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-VT-14](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_variable_transitions_pending_width.spec#L16-L34) `vtSsAPendingRowStaysWithinTheSignedPayoutWidth`<br>No external function leaves a pending row worth more than a signed 128-bit payout of either reserve. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |

#### State Transitions

| Properties | Status |
|---|---|
| [SS-ST-01](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_state_transitions.spec#L11-L25) `stSsCallKeepingTheShareSupplyNeverRaisesBothReserves`<br>A call that leaves the stable pool's share supply unchanged never raises both reserves at once. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/state_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-ST-02](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_state_transitions.spec#L27-L41) `stSsCallKeepingTheShareSupplyNeverLowersBothReserves`<br>A call that leaves the stable pool's share supply unchanged never lowers both reserves at once. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/state_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-ST-03](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_state_transitions.spec#L43-L55) `stSsShareSupplyGrowsOnlyWithTheFirstReserve`<br>The stable pool's share supply grows only with a deposit of the pool's first currency. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/state_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-ST-04](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_state_transitions.spec#L57-L69) `stSsShareSupplyGrowsOnlyWithTheSecondReserve`<br>The stable pool's share supply grows only with a deposit of the pool's second currency. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/state_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-ST-05](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_state_transitions.spec#L71-L83) `stSsShareSupplyFallsWithoutRaisingTheFirstReserve`<br>A call that retires stable pool shares never raises the pool's first reserve. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/state_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-ST-06](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_state_transitions.spec#L85-L97) `stSsShareSupplyFallsWithoutRaisingTheSecondReserve`<br>A call that retires stable pool shares never raises the pool's second reserve. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/state_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-ST-07](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_state_transitions.spec#L99-L112) `stSsPendingSharesLeaveBeforeTheLockEndsOnlyThroughTheBook`<br>An owner's pending shares drop before its commitment lock ends only when its book is closed. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/state_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-ST-08](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_state_transitions.spec#L114-L128) `stSsActiveRowMovesOnlyWithItsRentDebtRebased`<br>Outside the locked minimum, active shares move only with a rent debt re-based at the rent index. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/state_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-ST-09](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_state_transitions.spec#L130-L143) `stSsExitNeverLowersTheFirstReservePerShare`<br>A call that retires stable pool shares never lowers the pool's first reserve per remaining share. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/state_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-ST-10](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_state_transitions.spec#L145-L158) `stSsExitNeverLowersTheSecondReservePerShare`<br>A call that retires stable pool shares never lowers the pool's second reserve per remaining share. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/state_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |

#### High Level

| Properties | Status |
|---|---|
| [SS-HL-01](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L12-L33) `hlSsExactInputSwapNeverLowersTheInvariantInSwapOrder`<br>★ A fixed-input swap never lowers the stable pool's invariant. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-02](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L35-L56) `hlSsExactOutputSwapNeverLowersTheInvariantInTheHooksCheckOrder`<br>A fixed-output swap never lowers the stable pool's invariant as the hook checks it. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-03](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L58-L77) `hlSsSwapRaisesTheInputReserveByWhatItCharges`<br>A swap raises the stable pool's reserve of the currency taken in by exactly the input charged. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-04](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L79-L98) `hlSsSwapLowersTheOutputReserveByWhatItPays`<br>A swap lowers the stable pool's reserve of the currency paid out by exactly the output paid. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-05](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L100-L116) `hlSsLaterDepositMintsAtMostItsShareOfTheInvariantRise`<br>★ A deposit in a funded stable pool mints at most the share supply times the relative invariant rise. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-06](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L118-L134) `hlSsFirstDepositCreditsTheInvariantLessTheLockedRow`<br>The first deposit into an empty stable pool credits its owner the invariant less the locked minimum. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-07](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L136-L151) `hlSsPayoutLowersTheFirstReserveByThePendingSlice`<br>A payout lowers the stable pool's first reserve by the owner's pending slice, rounded down. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-08](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L153-L168) `hlSsPayoutLowersTheSecondReserveByThePendingSlice`<br>A payout lowers the stable pool's second reserve by the owner's pending slice, rounded down. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-09](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L170-L182) `hlSsBookClosureLowersTheFirstReserveByTheOwnersSlice`<br>Closing an owner's book lowers the pool's first reserve by all its shares' slice, rounded down. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-10](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L184-L196) `hlSsBookClosureLowersTheSecondReserveByTheOwnersSlice`<br>Closing an owner's book lowers the pool's second reserve by all its shares' slice, rounded down. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-11](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L198-L210) `hlSsWithdrawalRequestBanksTheRentEarnedSoFar`<br>A withdrawal request banks the rent the owner's active shares have earned so far. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-12](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L212-L223) `hlSsSettleRentSplitsWhatIsOwedWithoutLoss`<br>Settling rent splits a holder's owed rent exactly into the USDC paid and the rest kept banked. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-13](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L225-L236) `hlSsSweepKeepsTheFirstReserveWhileAGuarantorShareRemains`<br>A sweep leaves the stable pool's first reserve untouched while any Guarantor share remains. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-14](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L238-L249) `hlSsSweepKeepsTheSecondReserveWhileAGuarantorShareRemains`<br>A sweep leaves the stable pool's second reserve untouched while any Guarantor share remains. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-15](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L251-L262) `hlSsSweepLeavesNoFirstCurrencyClaimAboveTheReserve`<br>After a sweep, the stable pool's claims at the PoolManager on the first currency equal its reserve. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-16](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L264-L275) `hlSsSweepLeavesNoSecondCurrencyClaimAboveTheReserve`<br>After a sweep, the stable pool's claims at the PoolManager on the second currency equal its reserve. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-17](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L277-L286) `hlSsSweepResetsThePoolOnceOnlyTheLockedRowRemains`<br>A sweep empties the stable pool's share supply once only the locked minimum is left in it. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-18](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_stableswap_slice.spec#L10-L20) `hlSsInvariantNeverFallsWhenTheFirstReserveGrows`<br>For tiny reserves, the stable pool's invariant never falls when the first reserve grows. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/stableswap_slice.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [SS-HL-19](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_stableswap_slice.spec#L22-L32) `hlSsInvariantNeverFallsWhenTheSecondReserveGrows`<br>For tiny reserves, the stable pool's invariant never falls when the second reserve grows. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/stableswap_slice.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [SS-HL-20](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_stableswap_slice.spec#L34-L45) `hlSsSolvedReserveNeverGrowsWithTheKnownReserve`<br>For a tiny invariant, the reserve solved for it never grows as the known reserve grows. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/stableswap_slice.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [SS-HL-21](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_stableswap_slice.spec#L47-L58) `hlSsSolvedReserveNeverFallsWithTheInvariant`<br>For a tiny invariant, the reserve solved for it never falls as the invariant grows. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/stableswap_slice.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [SS-HL-22](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_stableswap_slice.spec#L60-L68) `hlSsInvariantNeverExceedsTheSumOfItsReserves`<br>For tiny reserves, the stable pool's invariant never exceeds the sum of its reserves. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/stableswap_slice.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [SS-HL-23](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_stableswap_slice.spec#L70-L80) `hlSsInvariantIsSymmetricWithinTwoWei`<br>For tiny reserves, swapping them moves the StableSwap invariant by at most two units. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/stableswap_slice.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [SS-HL-27](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L288-L295) `hlSsSettleRentLeavesLessThanOneUsdcUnitBanked`<br>Settling a holder's rent leaves less than one USDC unit banked with the stable pool. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-28](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L297-L330) `hlSsRoundTripNotLeaningAwayReturnsAtMostTheFirstCurrencyPaidIn`<br>A Guarantor round trip repays at most the first currency paid in, unless its deposit leaned second. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [SS-HL-29](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L332-L365) `hlSsRoundTripNotLeaningAwayReturnsAtMostTheSecondCurrencyPaidIn`<br>A Guarantor round trip repays at most the second currency paid in, unless its deposit leaned first. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [SS-HL-30](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L367-L382) `hlSsCoreBalanceMovesOnlyByDepositOrSweep`<br>No stable pool call but a deposit or sweep moves the protocol's tokens while it has no pool shares. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-HL-31](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L384-L400) `hlSsLaterDepositMintsTheWholeSupplysShareOfTheRise`<br>A deposit in a funded stable pool mints the whole supply's share of the invariant's rise, floored. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-32](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level.spec#L402-L427) `hlSsSwapSettlesWhereTheInvariantIsFirstRestored`<br>With two 18-decimal tokens, a swap ends at the first reserve that restores the curve's invariant. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-46](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_stableswap_slice.spec#L106-L114) `hlSsInvariantOfEqualReservesIsTheirSum`<br>For tiny reserves, the StableSwap invariant of two equal reserves is exactly their sum. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/stableswap_slice_equal_reserves.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-47](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_two_run_sweep.spec#L14-L47) `hlSsAClaimDonationBeforeASweepMovesOnlyItsPayout`<br>A claim donation before a sweep moves only what the sweep pays out, never a Guarantor's book. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/two_run_sweep.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-48](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_two_run_sweep.spec#L49-L81) `hlSsATokenDonationBeforeASweepMovesOnlyItsPayout`<br>A token donation before a sweep moves only what the sweep pays out, never a Guarantor's book. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/two_run_sweep.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-HL-49](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_two_run_sweep.spec#L83-L110) `hlSsASweepRunAgainFromOneStatePaysTheSame`<br>Replayed from one saved state, a sweep pays out exactly the same and leaves identical books. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/two_run_sweep.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Unit Tests

| Properties | Status |
|---|---|
| [SS-UT-01](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests.spec#L11-L18) `utSsHookAsksToBeCalledBeforeEveryInitialization`<br>The stable pool's hook asks the PoolManager to call it before every pool initialization. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-02](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests.spec#L20-L27) `utSsHookAsksToBeCalledBeforeEveryLiquidityAddition`<br>The stable pool's hook asks the PoolManager to call it before every liquidity addition. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-03](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests.spec#L29-L36) `utSsHookAsksToBeCalledBeforeEveryLiquidityRemoval`<br>The stable pool's hook asks the PoolManager to call it before every liquidity removal. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-04](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests.spec#L38-L45) `utSsHookAsksToBeCalledBeforeEverySwap`<br>The stable pool's hook asks the PoolManager to call it before every swap. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-05](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests.spec#L47-L54) `utSsHookAsksThePoolManagerToBookItsSwapDelta`<br>The stable pool's hook asks the PoolManager to apply the delta its swap callback returns. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-06](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests.spec#L56-L65) `utSsHookAsksForNoCallbackItLeavesUnimplemented`<br>No unimplemented callback is requested by the stable pool's hook. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-07](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests.spec#L67-L76) `utSsHookAsksForNoOtherReturnedDelta`<br>The stable pool's hook asks the PoolManager to honour no returned delta but its swap delta. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-08](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests.spec#L78-L90) `utSsSwapOverridesNoFee`<br>A stable pool swap overrides no pool fee, the pool charging none. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-09](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound.spec#L98-L108) `utSsAdmittedInitializationGetsTheAnswerThePoolManagerAccepts`<br>The stable pool's hook answers a pool opening it admits with the reply the PoolManager accepts. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-10](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests.spec#L92-L105) `utSsAdmittedSwapGetsTheAnswerThePoolManagerAccepts`<br>A swap the stable pool admits gets the reply the PoolManager accepts. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-11](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests.spec#L107-L114) `utSsSettleRentLeavesNothingClaimable`<br>Settling a holder's rent leaves that holder nothing claimable. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-12](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests.spec#L116-L126) `utSsPayoutPaysAtLeastTheCurrencyZeroMinimum`<br>A payout the stable pool completes pays at least the first currency's minimum its owner named. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-13](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests.spec#L128-L138) `utSsPayoutPaysAtLeastTheCurrencyOneMinimum`<br>A payout the stable pool completes pays at least the second currency's minimum its owner named. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-14](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests.spec#L140-L157) `utSsExactOutputSwapTakesSomeInput`<br>A fixed-output swap the stable pool completes takes in at least one unit of the input currency. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-15](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests.spec#L159-L167) `utSsClaimableRentIsWhatASettlementPays`<br>The claimable rent shown for a holder is exactly what a settlement then pays that holder. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-16](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound.spec#L110-L117) `utSsBindRecordsTheCurrencyIdItNames`<br>Binding the stable pool's hook records exactly the currency id the binding names. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-17](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound.spec#L119-L129) `utSsWadScalesReportsTheFrozenScalesInOrder`<br>The stable pool's scale view reports the frozen scale of its first currency, then of its second. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-18](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound.spec#L131-L141) `utSsUnboundHookShowsNoClaimableRent`<br>Until the stable pool's hook is bound, a valueless read of its claimable rent returns zero. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-21](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests_zero_amount.spec#L11-L28) `utSsAZeroAmountSwapPaysOutNothing`<br>A swap that specifies zero pays out nothing from the stable pool. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests_zero_amount.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-22](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests_swap_rounding.spec#L12-L37) `utSsASwapRoundsItsOutputDownAndItsInputUp`<br>A swap pays out at most the curve's output and charges at least its input, at each token's scale. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests_swap_rounding.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-UT-23](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests_refusing_fiat.spec#L25-L47) `utSsARipePayoutPaysTheFtLegWhenTheRwaFiatRefuses`<br>A ripe owner's payout pays the FT leg even when the rwaFiat refuses to pay that owner. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests_refusing_fiat.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Known issue #44](#issue-44) |
| [SS-UT-24](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests_refusing_fiat.spec#L49-L69) `utSsABookClaimPaysTheFtLegWhenTheRwaFiatRefuses`<br>A book claim pays the owner's FT leg even when the rwaFiat refuses to pay that owner. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests_refusing_fiat.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Known issue #44](#issue-44) |
| [SS-UT-25](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_wide_rules.spec#L38-L46) `utSsHookAsksForItsWholePermissionSetAndNothingElse`<br>Of the fourteen hook permission flags, the ssAMM hook sets exactly its five and leaves nine off. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/wide_rules.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Reachability

| Properties | Status |
|---|---|
| [SS-RC-01](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reachability.spec#L12-L29) `rcSsThePoolManagerCanCarryAnExactInputSwap`<br>The PoolManager can carry a fixed-input swap through the stable pool that moves both reserves. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RC-02](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reachability.spec#L31-L48) `rcSsThePoolManagerCanCarryAnExactOutputSwap`<br>The PoolManager can carry a fixed-output swap through the stable pool that moves both reserves. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RC-03](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reachability.spec#L50-L60) `rcSsTheCoreCanOpenThePoolWithAFirstDeposit`<br>The protocol can open an empty stable pool, its first deposit minting more than the locked minimum. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RC-04](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reachability.spec#L62-L72) `rcSsTheCoreCanAddToAFundedPool`<br>The protocol can add a deposit to a funded stable pool that mints new shares. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RC-06](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reachability.spec#L74-L88) `rcSsTheCoreCanPayOutAnOwnersPendingShares`<br>The protocol can pay out an owner's pending shares once their lock has run, lowering both reserves. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RC-08](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reachability.spec#L90-L100) `rcSsTheCoreCanSweepAnAbandonedPoolBackToEmpty`<br>The protocol can sweep a stable pool holding only its locked minimum back to an empty pool. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RC-10](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound.spec#L145-L160) `rcSsThePoolManagerCanOpenThePool`<br>The PoolManager can open the stable pool on two tokens, the hook recording the key and opener. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RC-12](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_stableswap_slice.spec#L84-L92) `rcSsTheSliceCanSolveAnInvariantOnTheBox`<br>For tiny reserves, the invariant can be computed for two nonzero reserves. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/stableswap_slice.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RC-13](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_stableswap_slice.spec#L94-L102) `rcSsTheSliceCanSolveAReserveOnTheBox`<br>For a tiny nonzero invariant, the other reserve can be solved for it. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/stableswap_slice.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RC-18](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reachability_last_correction.spec#L12-L40) `rcSsThePoolManagerCanCarryAnExactInputSwapOnTheLastCorrection`<br>The PoolManager can carry a fixed-input swap whose solved reserve needs the final correction. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reachability_last_correction.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RC-19](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests_refusing_fiat.spec#L71-L93) `rcSsARipeOwnerIsPaidBothLegsWhenNeitherRefuses`<br>With both tokens paying, the protocol can pay a ripe owner each token's slice, the FT's included. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests_refusing_fiat.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RC-20](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests_refusing_fiat.spec#L95-L115) `rcSsABookClaimPaysBothLegsWhenNeitherRefuses`<br>With both tokens paying, the protocol can close an owner's book, paying each token's slice. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/unit_tests_refusing_fiat.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RC-21](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_two_run_sweep.spec#L114-L139) `rcSsAClaimDonationSweepCanFollowAPayingSweepFromOneState`<br>After a paying sweep, a claim donation and a sweep from the same saved state can go through. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/two_run_sweep.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RC-22](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_two_run_sweep.spec#L141-L165) `rcSsATokenDonationSweepCanFollowAPayingSweepFromOneState`<br>After a paying sweep, a token donation and a sweep from the same saved state can go through. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/two_run_sweep.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RC-23](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_two_run_sweep.spec#L167-L186) `rcSsASweepCanRunAgainAfterAPayingSweepFromOneState`<br>After a sweep that pays out, the same sweep from the same saved state can still go through. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/two_run_sweep.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RC-25](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_wide_rules.spec#L26-L36) `rcSsThePoolManagersAfterSwapCallMeetsTheHooksRefusal`<br>The PoolManager's own call of afterSwap can reach the ssAMM hook and be refused there. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/wide_rules.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RC-27](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_wide_rules.spec#L63-L71) `rcSsADepositFromACallerOtherThanTheCoreMeetsItsGate`<br>A deposit from a caller other than the bound core can reach the ssAMM hook's core gate and fail. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/wide_rules.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Reverts

| Properties | Status |
|---|---|
| [SS-RV-01](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L11-L21) `rvSsBeforeAddLiquidityRefusesEveryCall`<br>The stable pool's hook refuses every beforeAddLiquidity call. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-02](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L23-L33) `rvSsBeforeRemoveLiquidityRefusesEveryCall`<br>The stable pool's hook refuses every beforeRemoveLiquidity call. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-03](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L35-L45) `rvSsAfterInitializeRefusesEveryCall`<br>The stable pool's hook refuses every afterInitialize call, a callback it does not implement. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-04](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L47-L58) `rvSsAfterAddLiquidityRefusesEveryCall`<br>The stable pool's hook refuses every afterAddLiquidity call, a callback it does not implement. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-05](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L60-L71) `rvSsAfterRemoveLiquidityRefusesEveryCall`<br>The stable pool's hook refuses every afterRemoveLiquidity call, a callback it does not implement. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-06](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L73-L83) `rvSsAfterSwapRefusesEveryCall`<br>The stable pool's hook refuses every afterSwap call, a callback it does not implement. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-07](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L85-L95) `rvSsBeforeDonateRefusesEveryCall`<br>The stable pool's hook refuses every beforeDonate call, a callback it does not implement. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-08](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L97-L107) `rvSsAfterDonateRefusesEveryCall`<br>The stable pool's hook refuses every afterDonate call, a callback it does not implement. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-09](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L109-L117) `rvSsUnlockCallbackRefusesEveryCall`<br>The stable pool's hook refuses every unlockCallback call, whatever data it carries. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-10](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L119-L129) `rvSsAddLiquidityRefusesACallerOtherThanTheCore`<br>The stable pool refuses a deposit from any caller but the protocol. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-11](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L131-L141) `rvSsAddLiquidityRefusesADepositMissingALeg`<br>The stable pool refuses a deposit with a zero amount of either token. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-12](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L143-L153) `rvSsAddLiquidityRefusesTheZeroOwner`<br>The stable pool refuses a deposit that names no owner for the shares it would mint. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-13](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L155-L165) `rvSsRequestRemoveLiquidityRefusesACallerOtherThanTheCore`<br>The stable pool refuses a withdrawal request from any caller but the protocol. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-14](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L167-L177) `rvSsRequestRemoveLiquidityRefusesNoSharesOrMoreThanTheOwnerHolds`<br>The stable pool refuses a withdrawal request of no shares or of more than the owner's active shares. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-15](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L179-L189) `rvSsRemoveLiquidityRefusesACallerOtherThanTheCore`<br>The stable pool refuses a withdrawal payout to any caller but the protocol. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-16](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L191-L203) `rvSsRemoveLiquidityRefusesAnOwnerWithNothingPending`<br>The stable pool refuses a withdrawal payout to an owner with no pending shares. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-17](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L205-L217) `rvSsRemoveLiquidityRefusesBeforeTheCommitmentLockEnds`<br>The stable pool refuses a withdrawal payout before the owner's commitment lock has run out. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-18](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L219-L229) `rvSsClaimBookRefusesACallerOtherThanTheCore`<br>The stable pool refuses to close a book for any caller but the protocol. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-19](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L231-L241) `rvSsClaimBookRefusesAnOwnerWithNoShares`<br>The stable pool refuses to close the book of an owner holding no share, active or pending. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-20](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L243-L253) `rvSsSweepRefusesACallerOtherThanTheCore`<br>The stable pool refuses a sweep from any caller but the protocol. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-21](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L255-L265) `rvSsSettleRentRefusesACallerOtherThanTheCore`<br>The stable pool refuses to settle rent for any caller but the protocol. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-24](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound.spec#L164-L177) `rvSsBindCurrencyRefusesIffAlreadyBoundOrNotTheInitializer`<br>Binding the stable pool's hook with no value fails exactly when bound or not called by its opener. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-26](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L267-L279) `rvSsAddLiquidityRefusesASaltNamingNoAddress`<br>The stable pool refuses a deposit whose owner salt has bits beyond an address. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-27](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L281-L293) `rvSsRemoveLiquidityRefusesASaltNamingNoAddress`<br>The stable pool refuses a withdrawal payout whose owner salt has bits beyond an address. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-29](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound.spec#L179-L200) `rvSsBeforeInitializeAdmitsTheFirstOpeningFromThePoolManager`<br>The stable pool's hook admits the PoolManager's valueless first opening on tokens up to 18 decimals. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-30](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound.spec#L202-L214) `rvSsBeforeInitializeRefusesOnceAPoolIsOpen`<br>The stable pool's hook refuses a pool opening once a pool is open, whoever asks. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-31](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L295-L308) `rvSsSettleRentFromTheCoreCompletes`<br>The protocol's valueless settlement of a holder's rent never fails while that rent fits in 256 bits. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-32](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L310-L326) `rvSsSwapRefusesASpecifiedAmountPastTheBoundInWad`<br>A stable pool swap whose specified amount is past the curve's bound is refused. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-34](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound.spec#L252-L270) `rvSsBeforeInitializeRefusesALegAboveEighteenDecimals`<br>The stable pool's hook refuses a pool opening on a token of more than 18 decimals. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound_wide_leg_refusal.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-35](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts.spec#L328-L355) `rvSsSwapRefusesASolveStillShortAfterThreeWei`<br>A swap is refused when its solved reserve, even three units higher, leaves the invariant short. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts_three_wei_raise.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-36](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_reverts_ripe_exit.spec#L13-L35) `rvSsRemoveLiquidityCompletesForARipeOwner`<br>A valueless protocol payout to a ripe owner, deadline ahead, no minimums, never fails within limits. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/reverts_ripe_exit.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-RV-37](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound_opener.spec#L19-L52) `rvSsThePoolAdmitsOneOpenerOnly`<br>The ssAMM pool admits one opener only: of two distinct senders, from one state, one is refused. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound_opener_admitted.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Known issue #277](#issue-277) |

#### Access Control

| Properties | Status |
|---|---|
| [SS-AC-01](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_access_control.spec#L11-L26) `acSsOnlyThePoolManagerTradesTheReserves`<br>Only the PoolManager moves the stable pool's reserves without moving its share supply. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-AC-02](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_access_control.spec#L28-L40) `acSsOnlyTheCoreMovesTheShareSupply`<br>Only the protocol moves the stable pool's share supply. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-AC-03](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_access_control.spec#L42-L54) `acSsOnlyTheCoreMovesAnOwnersActiveShares`<br>Only the protocol moves an owner's active shares in the stable pool. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-AC-04](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound.spec#L218-L229) `acSsOnlyThePoolsOpenerBindsTheCore`<br>Only the stable pool's opener moves the protocol binding of its hook. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-AC-05](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound.spec#L231-L248) `acSsOnlyThePoolManagerOpensThePool`<br>Only the PoolManager moves the pool key the stable pool's hook records. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-AC-06](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_access_control.spec#L56-L68) `acSsOnlyTheCoreMovesAnOwnersPendingShares`<br>Only the protocol moves an owner's pending shares in the stable pool. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-AC-07](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_access_control.spec#L70-L82) `acSsOnlyTheCoreMovesAnOwnersCommitmentLock`<br>Only the protocol moves an owner's commitment lock in the stable pool. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-AC-08](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_access_control.spec#L84-L96) `acSsOnlyTheCoreMovesAnOwnersRentDebt`<br>Only the protocol moves an owner's rent debt in the stable pool. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-AC-09](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_access_control.spec#L98-L110) `acSsOnlyTheCoreMovesAnOwnersBankedRent`<br>Only the protocol moves the rent an owner has banked with the stable pool. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/access_control.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [SS-AC-10](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_access_control.spec#L112-L131) `acSsOnlyThePoolManagerGetsThroughAPoolCallback`<br>No caller but the PoolManager gets through any pool callback of the stable pool's hook. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_calls/access_control.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-AC-11](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_wide_rules.spec#L12-L24) `acSsEveryCallbackTheHookDoesNotImplementRefusesEveryCall`<br>The ssAMM hook refuses every call of a pool callback it does not implement, whoever makes it. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/wide_rules.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SS-AC-12](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_wide_rules.spec#L48-L61) `acSsACallerOtherThanTheCoreIsRefusedAtEveryCoreOnlyEntry`<br>No caller but the bound core gets through any of the ssAMM hook's six core-only entries. | <a href="./confs/hooks/ssAMMHook/ssAMMHook_invariants/wide_rules.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

### MetaVifi_LinkedssAMMHook

- **External functions**
  - Invariants cross expansion only, transition rules neither
  - Four high-level rules walk each swap function
- **Scope**
  - One currency, two stand-in venues at most
  - Runs rent claim, Guarantor, swaps
  - OTC desk forward fill at expansion unchecked
  - Other core external functions cut, checked in MetaVifi
  - Hook external functions: beforeSwap only, others in ssAMMHook
- **Models**
  - Positive capped amplification; axiomatized StableSwap, rounding breaks cut
  - VARQMath sizing free but deterministic per input
  - OracleGate, VARQ payer: no refusals, nonzero rate
  - PoolManager: zero fee, no lock, refusals, callbacks
- **Premises**
  - Prices in band, expected-sign moves, donations refused
  - Nonzero forwarded owner; trusted factory wiring, distinct addresses
  - Venue values fixed per transaction, no venue reentry
- **Bounds**
  - Tokens fee-free, non-rebasing, never blocking
  - Balances within 128 bits, 18 decimals at most
  - Five holders per token, three per claim id
  - Loops up to 4 iterations

#### Valid State

| Properties | Status |
|---|---|
| [MS-VS-01](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state.spec#L6-L10) `rentDebtWithinEarnedAtTheCoreIndex`<br>A Guarantor's rent debt never exceeds what its active shares earned at the core's rent index. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MS-VS-02](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state.spec#L12-L23) `thetaClockReadsTheLiveTheta`<br>A live currency's theta clock reads below its floor exactly while its theta, the pool's D over its genesis D, is below it. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MS-VS-04](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state.spec#L25-L29) `coreLeavesTheHookNoFtAllowance`<br>The protocol never leaves the stable pool's hook an allowance over its FT. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MS-VS-05](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state.spec#L31-L35) `coreLeavesTheHookNoFiatAllowance`<br>The protocol never leaves the stable pool's hook an allowance over its rwaFiat. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MS-VS-06](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state.spec#L37-L46) `activeSharesSumToTheTotalWithTheRealCore`<br>The hook's active shares of every owner, the locked minimum included, add up to its active total. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MS-VS-07](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state.spec#L48-L62) `lockedRowHeldExactlyWhileThePoolHasSharesWithTheRealCore`<br>Under the protocol, the pool locks the minimum liquidity while it has active shares, else none. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MS-VS-08](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state.spec#L64-L68) `belowFloorImpliesOpenBreachWithTheRealHook`<br>Under the real hook, a currency whose theta clock reads below its floor has an open breach record. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MS-VS-10](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state_rent_funding.spec#L8-L49) `rentClaimsStayWithinTheBetaBookAndTheDoorDrift`<br>The rent live Guarantors can claim never exceeds the Beta book by more than one unit per call made. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |

#### Variable Transitions

| Properties | Status |
|---|---|
| [MS-VT-01](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_variable_transitions.spec#L9-L20) `vtMsNoDoorButASwapLetsClaimableRentOutgrowTheRentBook`<br>Only a swap lets the rent Guarantors can claim outgrow the rent book by over a unit in one call. | <a href="./confs/MetaVifi_LinkedssAMMHook/variable_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-VT-02](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_variable_transitions_genesis_d.spec#L26-L45) `vtMsGenesisDIsWrittenOnceByTheSeedAsThePoolsD`<br>Only a deposit made while no genesis D is recorded writes one, once, as the pool's D after it. | <a href="./confs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state/variable_transitions_genesis_d.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |

#### High Level

| Properties | Status |
|---|---|
| [MS-HL-01](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L8-L22) `hlMsDepositRaisesTheHookSupplyByTheSharesTheCoreReports`<br>A deposit adds exactly its reported shares to the active supply, plus the locked minimum when empty. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-02](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L24-L37) `hlMsDepositMovesNoOtherHoldersActiveShares`<br>A deposit through the protocol moves no other holder's active shares. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-03](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L39-L52) `hlMsDepositTakesFromTheCoreExactlyTheFtItNames`<br>A deposit takes from the protocol exactly the FT amount it names. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-04](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L54-L68) `hlMsDepositTakesFromTheCoreExactlyTheFiatItNames`<br>A deposit takes from the protocol exactly the rwaFiat amount it names. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-05](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L70-L86) `hlMsWithdrawalRequestMovesNoOtherHoldersShares`<br>A withdrawal request through the protocol moves no other holder's shares. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-06](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L88-L103) `hlMsPayoutReportsAsFtTheFtTheOwnerReceives`<br>A payout through the protocol reports as FT exactly the FT its owner receives. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_payout_sweep_swap_fee_split.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MS-HL-07](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L105-L123) `hlMsPayoutReportsAsFiatTheFiatTheOwnerReceives`<br>A payout through the protocol reports as rwaFiat exactly the rwaFiat its owner receives. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_payout_sweep_swap_fee_split.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MS-HL-08](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L125-L138) `hlMsPayoutMovesNoOtherHoldersPendingShares`<br>A payout through the protocol moves no other holder's pending shares. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-09](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L140-L155) `hlMsBookClosureReportsAsFtTheFtTheOwnerReceives`<br>A book closure through the protocol reports as FT exactly the FT its owner receives. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-10](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L157-L173) `hlMsBookClosureReportsAsFiatTheFiatTheOwnerReceives`<br>A book closure through the protocol reports as rwaFiat exactly the rwaFiat its owner receives. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-11](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L175-L189) `hlMsBookClosureMovesNoOtherHoldersShares`<br>A book closure through the protocol moves no other holder's shares, active or pending. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-12](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L191-L205) `hlMsSweepBooksIntoTheParkedFtExactlyTheFtTheCoreReceives`<br>A sweep books into the protocol's parked FT exactly the FT the protocol receives. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_payout_sweep_swap_fee_split.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MS-HL-13](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L207-L218) `hlMsRentClaimPaysTheClaimableRentCappedByTheBetaBook`<br>A rent claim settles the holder's claimable rent, capped by the Beta book. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-13a](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_rent_pro_rata.spec#L27-L42) `hlMsRentClaimPaysTheClaimableRentProRataToTheRentBook`<br>A rent claim pays the holder's claimable rent, capped by the rent book, in the share no loss wrote off. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_rent_pro_rata.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-14](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L220-L235) `hlMsOnlyGuarantorDoorsAndRentClaimsMoveBankedRent`<br>Only a deposit, a withdrawal request, a book closure or a rent claim moves a holder's rent records. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MS-HL-17](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L237-L263) `hlMsStableSwapLeavesTheCoresBooksUnchanged`<br>A stable swap leaves eleven of the protocol's books as they were. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_payout_sweep_swap_fee_split.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MS-HL-18](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L265-L277) `hlMsOnlyARentClaimLowersTheBetaBook`<br>No function but a rent claim lowers the Beta book. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MS-HL-21](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L279-L297) `hlMsDepositLeavesEveryGuarantorsClaimableRent`<br>A deposit leaves the Beta book, the rent index and each Guarantor's claimable rent where they were. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-22](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L299-L316) `hlMsWithdrawalRequestLeavesEveryGuarantorsClaimableRent`<br>A withdrawal request leaves the Beta book, rent index and each Guarantor's claimable rent unchanged. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-23](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L318-L335) `hlMsPayoutLeavesEveryGuarantorsClaimableRent`<br>A payout leaves the Beta book, the rent index and each Guarantor's claimable rent where they were. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-24](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L337-L352) `hlMsBookClosureLeavesEveryGuarantorsClaimableRent`<br>A book closure leaves the Beta book, rent index and each Guarantor's claimable rent where they were. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-26](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L354-L374) `hlMsRentClaimLowersTheBetaBookByAtMostTheClaimableRentItSettles`<br>A rent claim lowers the Beta book by no more than the claimant's rent falls, and moves no other's. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-28](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L376-L389) `hlMsOnlyGuarantorDoorsMoveAGuarantorsActiveShares`<br>Only a deposit, a withdrawal request or a book closure moves a Guarantor's active shares. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MS-HL-29](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L391-L403) `hlMsOnlyGuarantorExitsMoveAGuarantorsPendingShares`<br>Only a withdrawal request, a payout or a book closure moves a Guarantor's pending shares. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [MS-HL-30](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L405-L418) `hlMsFeeSplitDividesOverTheGuarantorsActiveShares`<br>The live base the protocol splits each fee over is exactly the hook's active Guarantor shares. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_payout_sweep_swap_fee_split.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MS-HL-32](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L420-L434) `hlMsClaimDonationLeavesTheta`<br>Claims donated to the stable pool's hook leave the currency's theta unchanged. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-34](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L436-L449) `hlMsARentClaimPaysItsHolderWhatItReturns`<br>A rent claim reports exactly the USDC its holder receives. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_rent_claim_payee.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-35](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_sweep_payee.spec#L10-L31) `hlMsSweepPaysTheSweptRwaFiatToTheIssuer`<br>A sweep pays the swept rwaFiat to the Issuer and keeps none of it in the protocol. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_sweep_payee.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MS-HL-36](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_removal_minima.spec#L10-L21) `hlMsRemovalPaysAtLeastBothMinimaInEitherKeyOrder`<br>A payout through the protocol that completes returns at least the FT and fiat minima its owner set. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_removal_minima.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MS-HL-37](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_rent_exact.spec#L10-L22) `hlMsRentClaimLowersTheBetaBookByExactlyItsPayout`<br>The Beta book falls by exactly the USDC a rent claim pays out. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_rent_exact.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MS-HL-38](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_deposit_books.spec#L10-L37) `hlMsDepositLeavesTheCoresBooksUnchanged`<br>A deposit leaves eleven of the protocol's books as they were. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_deposit_books.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MS-HL-39](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_swap_supplies.spec#L10-L31) `hlMsStableSwapMovesNoTokenSupply`<br>★ A stable swap mints and burns no token: the FT, RT, USDC, rwaFiat and pool share supplies stay. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_swap_supplies.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MS-HL-42](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_wide_rules.spec#L9-L30) `hlMsOnlyTheSwapsAndARentClaimMoveTheGuarantorsRent`<br>Only the core's swaps and its rent claim move the Beta book, the rent index or a Guarantor's rent. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_wide_rules.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-HL-43](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_wide_rules.spec#L46-L64) `hlMsAGuarantorDoorMovesNoOtherHoldersShares`<br>No Guarantor external function on the core moves another holder's shares, active or pending. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_wide_rules.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |

#### Unit Tests

| Properties | Status |
|---|---|
| [MS-UT-01](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_theta_formula.spec#L11-L23) `utMsThetaIsThePoolsDOverItsGenesisD`<br>Theta is the stable pool's D over its genesis D, in WAD; before the seed it reads the maximum. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_theta_formula.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-UT-02](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_theta_floor.spec#L13-L27) `utMsASetFloorLiesInTheBandAndTheClockReadsIt`<br>A floor governance sets lies in the core's band, and the theta clock then reads theta against it. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_theta_floor.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |

#### Reachability

| Properties | Status |
|---|---|
| [MS-RC-01](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L453-L464) `rcMsExpansionCanRaiseTheRentIndex`<br>An expansion can raise the Guarantors' rent index through the live shares the hook holds. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_expansion.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-RC-02](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L466-L477) `rcMsContractionCanRaiseTheRentIndex`<br>A contraction can raise the Guarantors' rent index through the live shares the hook holds. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_contraction.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-RC-03](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L479-L486) `rcMsGuarantorCanClaimAPositiveRentPayout`<br>A Guarantor can claim a positive rent payout through the protocol. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-RC-04](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L488-L497) `rcMsDepositCanCreditItsOwnerNewShares`<br>A deposit through the protocol can credit its owner new stable pool shares. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-RC-05](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L499-L510) `rcMsDepositCanOpenAnEmptyPoolAndLockItsFirstRow`<br>A deposit through the protocol can open an empty stable pool and lock its minimum. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-RC-06](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L512-L520) `rcMsWithdrawalRequestCanStartTheOwnersLock`<br>A withdrawal request through the protocol can start its owner's commitment lock. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-RC-07](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L522-L531) `rcMsPayoutCanPayTheOwnerBothLegs`<br>A payout through the protocol can pay its owner both of the pool's tokens. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-RC-08](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L533-L542) `rcMsBookClosureCanPayATerminatedCurrencysOwner`<br>A book closure on a terminated currency can pay its owner through the protocol. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-RC-10](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L544-L561) `rcMsExpansionWithNoLiveShareCanBookTheWholeFeeToTheVault`<br>An expansion with no live Guarantor share can book its whole fee to the vault. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_expansion.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-RC-11](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L563-L582) `rcMsStableSwapCanMoveTheThetaClock`<br>A stable swap can move the protocol's theta clock. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-RC-13](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_rent_terminated.spec#L10-L19) `rcMsRentCanBeClaimedOnATerminatedCurrency`<br>A Guarantor of a terminated currency can still claim a positive rent payout through the protocol. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_rent_terminated.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MS-RC-14](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_swap_terminated.spec#L10-L28) `rcMsAStableSwapCanRunOnATerminatedCurrency`<br>A stable swap on a terminated currency can pay out of the Guarantors' reserves. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_swap_terminated.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-RC-16](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_rent_forfeit.spec#L7-L24) `rcMsARentClaimCanPayTheWholeBetaBook`<br>A rent claim can pay out the whole Beta book. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_rent_forfeit.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-RC-17](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L584-L596) `rcMsGuarantorExitRequestCanCompleteWhilePaused`<br>A Guarantor's exit request can complete while a pause holds. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_guarantor_exit_paused.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-RC-18](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L598-L608) `rcMsGuarantorPayoutCanCompleteWhilePaused`<br>A Guarantor's payout can complete while a pause holds. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_guarantor_exit_paused.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-RC-19](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_paused_doors.spec#L10-L30) `rcMsAStableSwapCanRunWhilePaused`<br>A stable swap can pay out of the Guarantors' reserves while a pause holds. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_paused_doors.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MS-RC-20](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_paused_doors.spec#L32-L47) `rcMsAGuarantorDepositCanCompleteWhilePaused`<br>A Guarantor deposit through the protocol can credit new shares while a pause holds. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_paused_doors.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [MS-RC-22](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_wide_rules.spec#L32-L44) `rcMsAGuarantorDoorCanCompleteWhileAGuarantorHasRentToClaim`<br>A Guarantor external function on the core can complete while a Guarantor has rent to claim. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_wide_rules.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-RC-23](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_wide_rules.spec#L66-L79) `rcMsAGuarantorDoorCanCompleteWhileAnotherHolderHoldsShares`<br>A Guarantor external function on the core can complete while another holder holds shares. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_wide_rules.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-RC-25](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_variable_transitions_genesis_d.spec#L49-L62) `rcMsTheSeedDepositRecordsAGenesisD`<br>The seed deposit records a nonzero genesis D. | <a href="./confs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state/variable_transitions_genesis_d.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-RC-26](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_theta_floor.spec#L31-L41) `rcMsGovernanceCanSetAThetaFloor`<br>Governance can set a live currency's theta floor. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_theta_floor.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |

#### Reverts

| Properties | Status |
|---|---|
| [MS-RV-02a](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties.spec#L612-L633) `rvMsGuarantorExitRequestGoesThroughWhilePaused`<br>A pause refuses no Guarantor exit request that the keeper sends and the hook accepts. | <a href="./confs/MetaVifi_LinkedssAMMHook/properties_guarantor_exit_paused.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [MS-RV-06](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_swap_refusal.spec#L9-L22) `rvMsAStableSwapRefusesATerminatedCurrency`<br>The hook refuses a stable swap of a non-zero amount on a terminated currency. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <a href="./confs/MetaVifi_LinkedssAMMHook/properties_swap_refusal.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> [Issue #8](#issue-audit-8) |

### VifiUSDC

- **Scope**
  - Epoch funding pair checked only when claims fit
  - Claim isolation rules cut unmarked-loss float-cover breaks
- **Models**
  - Core model: 128-bit amounts, some refusals dropped
- **Premises**
  - Real-core facts assumed: float, purse, watermarks, ceilings
  - No permit naming the vault itself as owner
  - OpenZeppelin share ledger: supply equals balances
  - Vault over core's USDC
  - Core, keeper, governance distinct
- **Bounds**
  - Redeem request lists of at most two epochs
  - Tokens fee-free, non-rebasing, never blocking
  - Balances within 128 bits, 18 decimals at most
  - Five holders per token at most
  - Loops up to 3 iterations

#### Valid State

| Properties | Status |
|---|---|
| [VU-VS-02](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L6-L9) `escrowCoversEveryUnpricedRequest`<br>The shares the vault holds in escrow cover every share requested into an epoch not yet priced. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-03](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L11-L14) `vaultNamesNoOperator`<br>No account is an operator of the vault's own address. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-04](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L16-L19) `vaultGrantsNoShareAllowance`<br>The vault's own address grants no share allowance. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-05](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L21-L24) `batchIsTheSumOfRequests`<br>An epoch's requested total equals the sum of the shares each user requested into it. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-06](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L26-L29) `controllerClaimsAtMostItsRequest`<br>A user never claims or clears more shares of an epoch than they requested into it. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-07](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L31-L34) `epochClaimTotalIsTheSumOfClaims`<br>An epoch's claimed total equals the sum of what each user claimed or cleared in it. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-08](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L36-L39) `epochClaimTotalAtMostTheBatch`<br>An epoch's claimed shares never exceed its requested shares. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-09](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L41-L44) `outstandingObligationIsWhatOpenEpochsOwe`<br>The vault's outstanding obligation equals what every priced epoch with shares left still owes. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-10](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L46-L63) `epochDeliversAtMostItsFunding`<br>If each claimer's share fits (assumed), an epoch never pays out more USDC than reserved for it. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-11](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L65-L68) `epochFundingAtMostItsObligation`<br>The protocol never reserves more for an epoch than the epoch owes. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-12](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L70-L73) `unpricedEpochOwesNothing`<br>An epoch not yet priced owes nothing. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-13](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L75-L78) `unpricedEpochIsUnfunded`<br>An epoch not yet priced has had nothing reserved for it. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-14](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L80-L83) `unpricedEpochDeliveredNothing`<br>An epoch not yet priced has paid out nothing. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-15](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L85-L88) `unpricedEpochHasNoClaims`<br>No share of an epoch not yet priced has been claimed or discharged. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-16](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L90-L93) `settlementEpochNotPastTheOpenEpoch`<br>The settlement epoch never runs ahead of the epoch open for requests. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-17](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L95-L98) `everyEpochBeforeSettlementIsPriced`<br>Every epoch from the first up to the settlement epoch, exclusive, is priced. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-18](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L100-L103) `pricedEpochIsBeforeTheOpenEpoch`<br>A priced epoch is always earlier than the epoch open for requests. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-19](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L105-L108) `pricedEpochIsNotPastSettlement`<br>No epoch past the settlement epoch is priced. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-20](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L110-L114) `pricedSettlementEpochStillHasSharesToClaim`<br>A priced settlement epoch still has shares left to claim. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-21](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L116-L119) `unopenedEpochHasNoCutoff`<br>An epoch the vault has not opened yet has no cutoff. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-22](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L121-L124) `entryFeeWithinCap`<br>The entry fee never exceeds its 100 bps ceiling. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-23](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L126-L129) `exitFeeWithinCap`<br>The exit fee never exceeds its 100 bps ceiling. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-24](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L131-L134) `managementFeeWithinCap`<br>The management fee never exceeds its 200 bps a year ceiling. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-25](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L136-L139) `performanceFeeWithinCap`<br>The performance fee never exceeds its 2000 bps ceiling. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-26](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L141-L144) `cooldownAtLeastMinimum`<br>The cooldown is never shorter than one day. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-27](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L146-L149) `cooldownAtMostEpochLength`<br>The cooldown never exceeds the epoch length. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-28](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L151-L154) `epochLengthAtLeastMinimum`<br>The epoch length is never shorter than one day. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-29](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L156-L159) `epochLengthAtMostMaximum`<br>The epoch length never exceeds thirty days. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-30](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L161-L164) `eligibilityNotBeforeCutoff`<br>No epoch becomes eligible for pricing before its request window closes. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-31](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L166-L171) `cutoffsStrictlyIncrease`<br>Each opened epoch's cutoff is strictly later than the cutoff of the epoch before it. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-32](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L173-L178) `controllerEpochListAscends`<br>A user's list of epochs holding a request is strictly ascending. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-33](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L180-L188) `queuedEpochIsListed`<br>With at most three list entries, an epoch queued for a user appears in that user's list of epochs. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-34](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L190-L195) `listedEpochIsQueued`<br>Every epoch in a user's list of epochs is flagged as queued for that user. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-35](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L197-L200) `claimHeadWithinList`<br>A user's claim position never runs past the end of their list of epochs. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-36](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L202-L206) `listedEpochNotPastTheOpenEpoch`<br>No epoch in a user's list of epochs is later than the epoch open for requests. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-37](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L208-L211) `feeRemainderBelowOneUsdcUnit`<br>The time fee remainder carried between accruals stays below one USDC unit. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-38](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state_solo.spec#L7-L24) `reservationIsWhatOpenEpochsHoldFunded`<br>If each claimer's share fits (assumed), the reserve matches priced open epochs' unpaid funding. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-39](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L213-L216) `epochIndexAtLeastOne`<br>The epoch open for requests is never below the first epoch. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-40](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L218-L221) `settlementEpochAtLeastOne`<br>The settlement epoch is never below the first epoch. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-41](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L223-L226) `queuedEpochHasABatch`<br>An epoch queued for a user always holds requested shares. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-42](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L228-L231) `usdcImmutablesAgree`<br>The token the vault moves as USDC is the asset it was built over. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-43](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L233-L236) `coreIsNonzero`<br>The vault was built over a nonzero protocol address. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-44](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L238-L241) `assetIsNonzero`<br>The vault's asset is a nonzero address. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-45](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L243-L246) `governanceIsNonzero`<br>The vault was built over a nonzero governance. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-46](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L248-L251) `epochRemainderIsTheSumOfUnclaimed`<br>An epoch's unclaimed shares equal the sum of every user's unclaimed shares in it. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-47](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L253-L257) `epochDeliversAtMostItsClaimsWorth`<br>An epoch never pays more than its claimed shares' pro rata part of what it owes. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-48](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L259-L262) `controllerRequestAtMostTheBatch`<br>A user's request into an epoch never exceeds that epoch's requested total. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-49](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state.spec#L264-L269) `listedEpochHoldsABatch`<br>Every epoch in a user's list of epochs holds requested shares. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VS-50](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state_epoch_bound.spec#L5-L14) `openEpochCutoffAtLeastOneDayPerEpoch`<br>The open redemption epoch's cutoff is at least one day times its number. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/valid_state_epoch_bound.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Variable Transitions

| Properties | Status |
|---|---|
| [VU-VT-01](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L16-L27) `vtVuHighWaterMarkNeverDecreases`<br>The high water mark the performance fee is charged against is never lowered. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-02](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L29-L40) `vtVuPricedEpochStaysPriced`<br>Once an epoch is priced it stays priced. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-03](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L42-L54) `vtVuPricedEpochKeepsItsPrice`<br>★ A priced epoch's share price never changes. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-04](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L56-L69) `vtVuPricedEpochKeepsItsObligation`<br>A priced epoch's obligation never changes. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-05](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L71-L83) `vtVuOpenEpochStepsByAtMostOne`<br>The epoch open for requests moves forward by at most one epoch in a call. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-06](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L85-L96) `vtVuSettlementEpochNeverMovesBack`<br>The settlement epoch never moves back. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-07](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L98-L110) `vtVuSettlementEpochStepsByAtMostOne`<br>The settlement epoch moves forward by at most one epoch in a call. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-08](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L112-L123) `vtVuClaimCursorNeverMovesBack`<br>A user's claim position never moves back. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-09](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L125-L136) `vtVuEpochFundingNeverDecreases`<br>What the protocol has reserved for an epoch never decreases. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-10](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L138-L151) `vtVuFeeAccrualTimeNeverMovesBack`<br>The time of the last fee accrual never moves back while chain time moves forward. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-11](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L153-L165) `vtVuManagerFeesQueuedOrBookedNeverShrink`<br>The manager's fees, queued in the vault or credited in the protocol, never shrink. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-12](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L167-L182) `vtVuQueuedFeesRiseOnlyThroughAChargingCall`<br>The queued manager fees rise only through a deposit, a mint, a fulfilment or a fee change. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-13](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L184-L196) `vtVuOutstandingObligationRisesOnlyThroughFulfilment`<br>The vault's outstanding obligation rises only when an epoch is priced. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-14](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L198-L219) `vtVuNoCallChangesTheVaultsUsdcBalance`<br>No call of the vault changes its USDC balance unless a claim pays the vault itself. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions_usdc_held.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-15](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L221-L234) `vtVuOpenedEpochKeepsItsCutoff`<br>An opened epoch keeps the cutoff it opened with, whatever retiming follows. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-16](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L236-L250) `vtVuOpenedEpochKeepsItsEligibility`<br>An opened epoch keeps its earliest fulfilment time, whatever retiming follows. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-17](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L252-L267) `vtVuOnlyTheSettlementEpochIsFunded`<br>No call adds funding to any epoch but the settlement epoch it started with. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions_settlement_funding.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-18](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions.spec#L269-L284) `vtVuNoManagerFeeGrowsWhileEveryRateIsZero`<br>While every fee rate is zero, the manager's fees, queued or credited, never grow. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions_zero_fee_rates.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-19](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions_epoch_cursors.spec#L16-L30) `vtVuTheVaultsOwnSharesFallOnlyAtPricing`<br>The shares the vault holds in escrow leave it only when an epoch is priced. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions_epoch_cursors.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-20](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions_epoch_cursors.spec#L32-L48) `vtVuShareSupplyMovesOnlyByADepositAMintOrAPricing`<br>The share supply moves only by a deposit, a mint or the pricing of an epoch. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions_epoch_cursors.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-21](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions_epoch_cursors.spec#L50-L65) `vtVuABatchIsFixedFromItsCutoff`<br>An epoch's requested shares never change once its request window has closed. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions_epoch_cursors.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-23](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions_epoch_cursors.spec#L67-L85) `vtVuSettlementMovesOnlyPastAWholeOrClosedEpoch`<br>Settlement moves past an epoch only once that epoch is fully funded or fully claimed. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions_epoch_cursors.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-24](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions_epoch_writes.spec#L18-L32) `vtVuAnEpochsPriceAndObligationMoveOnlyAsItIsPriced`<br>An epoch's price and obligation move only in the call that prices it. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions_epoch_writes.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-25](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions_epoch_writes.spec#L34-L49) `vtVuAnEpochsPaidRisesOnlyByTheCoresNewReservation`<br>An epoch's funding rises only by the USDC the protocol newly reserves in the same call. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions_epoch_writes.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-VT-26](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions_closing_release.spec#L39-L55) `vtVuAClosingCallReleasesTheEpochsRemainderAtOnce`<br>A call closing a priced epoch with a remainder releases exactly that remainder to the core at once. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions_closing_release.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VU-VT-27](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions_fee_booking.spec#L38-L55) `vtVuAFeeBookingAsksForTheWholeQueueAndKeepsTheRest`<br>A fee booking asks for the whole queue, keeps the unbooked part, and the purse gains the rest. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions_fee_booking.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VU-VT-29](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions_priced_epoch_fields.spec#L18-L35) `vtVuAPricedEpochKeepsItsBatchAndItsTwoTimes`<br>A priced epoch keeps its batch, cutoff time and eligible time, whatever is called. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions_priced_epoch_fields.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### State Transitions

| Properties | Status |
|---|---|
| [VU-ST-01](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions.spec#L16-L30) `stVuPricingAnEpochBurnsExactlyItsBatch`<br>Pricing an epoch burns exactly the epoch's requested shares from the supply. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/state_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-ST-02](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions.spec#L32-L47) `stVuPricingAnEpochBurnsItsBatchFromTheEscrow`<br>Pricing an epoch takes its requested shares out of the vault's escrow. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/state_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-ST-03](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions.spec#L49-L63) `stVuPricingAnEpochAddsItsObligationToTheOutstanding`<br>Pricing an epoch adds exactly the epoch's new obligation to what the vault owes. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/state_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-ST-04](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions.spec#L65-L78) `stVuOnlyTheSettlementEpochIsPriced`<br>Only the settlement epoch is ever priced. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/state_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-ST-05](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions.spec#L80-L93) `stVuNoEpochIsPricedBeforeItsEligibleTime`<br>No epoch is priced before its earliest fulfilment time. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/state_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-ST-06](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions.spec#L95-L111) `stVuPricedObligationIsTheBatchValueLessTheExitFee`<br>A newly priced epoch owes its requested shares at its price, rounded down, less the exit fee. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/state_transitions.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VU-ST-06a](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions_fee_up.spec#L19-L35) `stVuPricedObligationIsTheBatchValueLessTheExitFeeRoundedUp`<br>A newly priced epoch owes its shares at its price, rounded down, less the exit fee rounded up. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/state_transitions_fee_up.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-ST-07](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions.spec#L113-L127) `stVuPayoutLowersTheOutstandingByAtLeastWhatItPays`<br>A payout from an epoch lowers what the vault owes by at least the USDC it pays. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/state_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-ST-08](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions.spec#L129-L142) `stVuPayoutClaimsSharesOfItsEpoch`<br>A payout from an epoch always claims shares of that epoch. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/state_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-ST-09](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions.spec#L144-L159) `stVuPaidClaimStaysWithinTheControllersProRataShare`<br>★ A paid claim never takes a user past their pro rata share of what the epoch has been funded. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/state_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-ST-10](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions.spec#L161-L173) `stVuRequestJoinsOnlyTheOpenEpoch`<br>A redemption request joins only the epoch open for requests. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/state_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-ST-11](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions.spec#L175-L189) `stVuRequestGrowsTheBatchByTheControllersRequest`<br>A new request grows its epoch's requested shares by exactly the shares it requests. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/state_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-ST-12](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions.spec#L191-L205) `stVuBatchGrowsOnlyAsTheEscrowTakesTheShares`<br>An epoch's requested shares grow only as the vault takes the same shares into escrow. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/state_transitions.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-ST-13](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions.spec#L207-L223) `stVuAnEpochPricedOwingNothingReleasesSettlement`<br>An epoch priced owing nothing never holds the next one back. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/state_transitions_zero_obligation.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-ST-14](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions.spec#L225-L241) `stVuAnOpenedEpochIsEligibleACooldownAfterItsCutoff`<br>An epoch opens eligible one cooldown after its cutoff, at the cooldown in force when it opens. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/state_transitions_epoch_grid.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-ST-15](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions.spec#L243-L261) `stVuANewCutoffLiesWholeEpochLengthsAfterTheLast`<br>An epoch opens with its cutoff a whole number of epoch lengths after the cutoff before it. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/state_transitions_epoch_grid.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-ST-16](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_state_transitions_one_epoch_payout.spec#L18-L32) `stVuNoCallPaysOutOfTwoEpochs`<br>No call pays USDC out of two epochs. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/state_transitions_one_epoch_payout.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### High Level

| Properties | Status |
|---|---|
| [VU-HL-01](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level_legs.spec#L17-L34) `hlVuOneRedemptionPricesAtTheHead`<br>A redemption pays the exact price of the user's oldest unclaimed epoch, whose totals stay unchanged. | <a href="./confs/vault/VifiUSDC/VifiUSDC_high_level/high_level_legs.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-HL-02b](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level_no_unmarked_loss.spec#L17-L34) `hlVuRedeemWithNoUnmarkedLossLeavesAnotherControllersClaimUnchanged`<br>Funded, with no loss awaiting its mark, a redemption never moves another user's claim. | <a href="./confs/vault/VifiUSDC/VifiUSDC_high_level/high_level_no_unmarked_loss.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-HL-04](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level.spec#L17-L29) `hlVuDustClearingLeavesAnotherControllersClaimUnchanged`<br>While the vault is funded, clearing one user's dust never changes another user's claim. | <a href="./confs/vault/VifiUSDC/VifiUSDC_high_level/high_level.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-HL-05](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level.spec#L31-L48) `hlVuAClaimUnderAnUnmarkedLossNeverShutsOtherClaimantsOut`<br>A claim under an unmarked loss never starts the wait for every other claimant. | <a href="./confs/vault/VifiUSDC/VifiUSDC_high_level/high_level.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VU-HL-37](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level_dust_only.spec#L17-L31) `hlVuDustClearingDischargesOnlyWhatCannotPay`<br>Dust clearing closes only priced requests worth less than one smallest USDC unit. | <a href="./confs/vault/VifiUSDC/VifiUSDC_high_level/high_level_dust_only.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-HL-38](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level_fee_change_mark.spec#L24-L36) `hlVuAFeeChangeBillsTheManagementFeeOnlyAfterAMark`<br>A fee change bills the elapsed management fee only after the keeper marks the yield. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <a href="./confs/vault/VifiUSDC/VifiUSDC_high_level/high_level_fee_change_mark.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> [Issue #16](#issue-audit-16) |
| [VU-HL-39](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level_fee_change_mark.spec#L38-L52) `hlVuAFeeChangeBillsTheOldPerformanceRateOnlyAfterAMark`<br>Once time has passed, a fee change bills the old performance rate only after the keeper's mark. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <a href="./confs/vault/VifiUSDC/VifiUSDC_high_level/high_level_fee_change_mark.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> [Issue #16](#issue-audit-16) |
| [VU-HL-48](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_two_run_claims.spec#L19-L44) `hlVuARedemptionRunAgainFromOneStatePaysTheSame`<br>While idle USDC covers it, a redemption rerun from one saved state goes through and pays as before. | <a href="./confs/vault/VifiUSDC/VifiUSDC_high_level/two_run_claims_one_residual.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-HL-53](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_claim_friction.spec#L17-L46) `hlVuAClaimCostsTheStayersExactlyTheFrictionTheFloatAbsorbs`<br>A claim never costs the holders who stay more than the venue loss spare cash covers. | <a href="./confs/vault/VifiUSDC/VifiUSDC_high_level/claim_friction.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-HL-54](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_claim_friction.spec#L48-L65) `hlVuAClaimNeverLowersTheStayersSharePriceByMoreThanOneUnit`<br>A withdrawal or a redemption never lowers the holders' share price by more than one unit. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/vault/VifiUSDC/VifiUSDC_high_level/claim_friction.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> [Issue #24](#issue-audit-24) |
| [VU-HL-54a](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_claim_friction.spec#L67-L86) `hlVuAClaimCostsTheStayersAtMostTwoUnitsPerVenuePull`<br>A claim costs the holders who stay at most two raw USDC units for each venue pull it makes. | <a href="./confs/vault/VifiUSDC/VifiUSDC_high_level/claim_friction.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-HL-55](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level_epoch_close_release.spec#L18-L31) `hlVuAClosedEpochHasDeliveredAllItWasFunded`<br>A call that closes an epoch leaves none of the USDC the epoch was funded undelivered. | <a href="./confs/vault/VifiUSDC/VifiUSDC_high_level/high_level_epoch_close_release.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Issue #50](#issue-audit-50), acknowledged |

#### Unit Tests

| Properties | Status |
|---|---|
| [VU-UT-01a](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_fee_change_marked.spec#L25-L50) `utVuFeeChangeBillsTheElapsedTimeAtTheOldRateOnTheMarkedNav`<br>With no performance fee a fee change marks, then bills the time at the old rate, at most marked NAV. | <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/fee_change_marked.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-02](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests.spec#L16-L32) `utVuSwitchingThePerformanceFeeOnLiftsTheHighWaterMark`<br>Switching the performance fee on lifts the high water mark to the share price, if that is higher. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-03](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests.spec#L34-L43) `utVuFeeChangeStoresItsFourRates`<br>A fee change stores the four rates it is given. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-04](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests.spec#L45-L53) `utVuRetimingStoresItsCooldownAndEpochLength`<br>A retiming stores the cooldown and the epoch length it is given. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-05](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests.spec#L55-L63) `utVuSetOperatorRecordsTheCallersApproval`<br>Setting an operator records the caller's approval of it as given. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-06](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests.spec#L65-L76) `utVuAPricingDoorMarksTheBookOnce`<br>Each deposit, mint or epoch pricing requests exactly one valuation update. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_pricing_mark.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-07](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests.spec#L78-L92) `utVuLiveNavReadsZeroOnceTheSeniorClaimsReachTheNav`<br>The holders' equity reads zero once debts and fees reach the vault's net asset value. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_nav_reads.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-08](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests.spec#L94-L105) `utVuSharesSentToTheVaultLeaveTheSharePrice`<br>Shares sent straight to the vault leave the share price as it was. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_nav_reads.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-09](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests.spec#L107-L119) `utVuUsdcSentToTheVaultLeavesTheHoldersNav`<br>USDC sent straight to the vault leaves the holders' net asset value as it was. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_nav_reads.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-10](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_empty_vault_offset.spec#L16-L27) `utVuAnEmptyVaultCountsATrillionShareUnitsPerRawUnit`<br>With no shares and no net assets, each smallest USDC unit converts to 10^12 share units. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_empty_vault_offset.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-11](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_first_deposit_mark.spec#L16-L27) `utVuAFirstDepositLeavesTheSharePriceAtMostTheMark`<br>A deposit into a vault with no shares leaves the share price at or under the high water mark. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_first_deposit_mark.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-12](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_no_fee_under_mark.spec#L16-L29) `utVuNoPerformanceFeeAtOrBelowTheMark`<br>A fee change bills no performance fee while the share price is at or under the high water mark. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [VU-UT-12a](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_fee_change_marked.spec#L106-L124) `utVuNoPerformanceFeeAtOrBelowTheMarkOnTheMarkedPrice`<br>With no management fee, a fee change bills no performance fee at a marked price at most the mark. | <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/fee_change_marked.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-13](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_fee_clock.spec#L17-L26) `utVuADepositOrAMintRestartsTheFeeClock`<br>A deposit or a mint restarts the fee clock at its own time. | <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/unit_tests_fee_clock.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-14](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_total_assets_net.spec#L16-L28) `utVuTotalAssetsLeaveOutTheSeniorClaims`<br>The total assets never count the unpaid obligations or the pending fees. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_total_assets_net.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-15](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_share_price_net.spec#L16-L29) `utVuSharePriceLeavesOutTheSeniorClaims`<br>The share price never counts the unpaid obligations or the pending fees. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_share_price_net.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-16](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_first_mint_mark.spec#L16-L27) `utVuAFirstMintLeavesTheSharePriceAtMostTheMark`<br>A mint into a vault with no shares leaves the share price at or under the high water mark. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_first_mint_mark.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-17](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_pending_until_funded.spec#L16-L28) `utVuAPayableRequestPendsUntilItsEpochIsFullyFunded`<br>While a request can still pay, it shows pending shares until its epoch is fully funded. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_pending_until_funded.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-18](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_request_views_sum.spec#L16-L29) `utVuTheRequestViewsAddUpToTheRequest`<br>While a request can still pay, its pending and claimable views and its claims add up to its shares. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_request_views_sum.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-19](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_withdraw_shares_rounding.spec#L16-L31) `utVuAWithdrawalDischargesAtLeastTheSharesItsUsdcIsWorth`<br>A withdrawal discharges at least the shares its USDC is worth at its epoch's rate. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_withdraw_shares_rounding.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-20](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_withdraw_exact_ask.spec#L16-L29) `utVuAWithdrawalBooksExactlyTheUsdcAskedFor`<br>A withdrawal records exactly the USDC requested as paid out of its epoch. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_withdraw_exact_ask.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-21](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_convert_to_shares_net.spec#L16-L31) `utVuConvertToSharesPricesTheNettedNav`<br>The share conversion prices at the net asset value less debts and pending fees, rounded down. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_convert_to_shares_net.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-22](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_convert_to_assets_net.spec#L16-L30) `utVuConvertToAssetsLeavesOutTheSeniorClaims`<br>The asset conversion never counts the unpaid obligations or the pending fees. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_convert_to_assets_net.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-23](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_deposit_rounding.spec#L16-L30) `utVuADepositNeverMintsMoreThanItsNetAssetsBuy`<br>★ A deposit never mints more shares than its net assets buy at the price it mints at. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_deposit_rounding.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-24a](./specs/vault/VifiUSDC/VifiUSDC_pricing/VifiUSDC_pricing_mint_price_kept_lemmas.spec#L32-L50) `utVuAMintsGrossLessItsFeeKeepsThePriceUpOnlyByRounding`<br>A mint's net joining the book never lowers the share price, nor lifts it past rounding. | <a href="./confs/vault/VifiUSDC/VifiUSDC_pricing/pricing_mint_price_kept_lemmas.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [VU-UT-24b](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_mint_price_kept_fee_up.spec#L43-L64) `utVuAMintChargesItsGrossAndKeepsThePriceUpOnlyByRounding`<br>A mint charges its exact gross and leaves the share price kept, raised only by rounding. | <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/unit_tests_mint_price_kept_fee_up.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [VU-UT-25a](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_fee_change_marked.spec#L78-L104) `utVuThePerformanceMarkReadsThePriceAfterTheManagementFeeOnTheMarkedNav`<br>With both fees on, a fee change lifts the mark only on marked gain left after the management fee. | <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/fee_change_marked.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-26a](./specs/vault/VifiUSDC/VifiUSDC_pricing/VifiUSDC_pricing_fulfilment_price_kept_lemmas.spec#L31-L49) `utVuABatchPaidAtTheFlooredStrikeKeepsThePriceUpOnlyByRounding`<br>A batch burned at the floored strike never lowers the share price, nor lifts it past rounding. | <a href="./confs/vault/VifiUSDC/VifiUSDC_pricing/pricing_fulfilment_price_kept_lemmas.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-26b](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_fulfilment_price_kept.spec#L42-L61) `utVuAFulfilmentKeepsThePriceAtItsStrikeUpOnlyByRounding`<br>A fulfilment leaves the share price at or above its strike, raised only by rounding. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_fulfilment_price_kept.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-27a](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_fee_change_marked.spec#L52-L76) `utVuFeeChangeBillsTheGainAboveTheMarkAtTheOldRateOnTheMarkedPrice`<br>With no management fee, a fee change marks, then bills high-water gain at the old performance rate. | <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/fee_change_marked.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-28](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_erc7575_interface.spec#L7-L10) `utVuTheVaultClaimsTheErc7575InterfaceId`<br>The vault claims the ERC-7575 interface id, as ERC-7540 asks of a conforming vault. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_erc7575_interface.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Known issue #331](#issue-331) |
| [VU-UT-29](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_entry_fee_floor.spec#L28-L42) `utVuADepositChargesAtLeastItsEntryFeeRate`<br>With no time fee a deposit's entry fee is at least its bps of the deposit, none left with the payer. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/unit_tests_entry_fee_floor.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> [Issue #21](#issue-audit-21) |
| [VU-UT-30](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_perf_fee_switch_mark.spec#L18-L31) `utVuSwitchingThePerformanceFeeOnMarksFirst`<br>Switching the performance fee on with shares outstanding marks the yield first, so the fee starts after it. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/unit_tests_perf_fee_switch_mark.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> [Issue #16](#issue-audit-16) |
| [VU-UT-31](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_exit_fee_queued.spec#L19-L46) `utVuAnExitFeeChangeLeavesQueuedSharesAtTheirRequestFee`<br>An exit-fee change never changes what shares already queued in a redemption request are paid. | <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/unit_tests_exit_fee_queued.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Known issue #332](#issue-332) |
| [VU-UT-31a](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_exit_fee_queued_ceil.spec#L20-L48) `utVuAnExitFeeChangeLeavesQueuedSharesAtTheirRequestFeeRoundedUp`<br>An exit-fee change never changes the rounded-up fee charged on shares already queued. | <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/unit_tests_exit_fee_queued_ceil.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Known issue #332](#issue-332) |
| [VU-UT-33](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_fee_before_capital.spec#L30-L42) `utVuADepositOrAMintBillsTheIntervalBeforeItsCapitalArrives`<br>A deposit or mint charges the fees accrued so far before its USDC enters the protocol. | <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/unit_tests_fee_before_capital.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-34](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_request_id.spec#L18-L26) `utVuARequestReturnsTheEpochItJoinedAsItsId`<br>A redemption request returns as its id the epoch its shares joined, never epoch zero. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_request_id.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-36](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_fee_floor_faces.spec#L28-L42) `utVuAMintChargesAtLeastItsEntryFeeRate`<br>With no time fee a mint's entry fee is at least its bps of its gross, none left with the payer. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/unit_tests_fee_floor_faces.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> [Issue #21](#issue-audit-21) |
| [VU-UT-37](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_fee_floor_faces.spec#L44-L57) `utVuAStrikeChargesAtLeastItsExitFeeRate`<br>An epoch strike's exit fee is at least its bps of the batch's gross obligations. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/unit_tests_fee_floor_faces.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> [Issue #21](#issue-audit-21) |
| [VU-UT-38](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_preview_nav.spec#L18-L27) `utVuAPreviewWithTheVenueGainMarkedPricesAtTheLiveNav`<br>With the venue gain all marked, a deposit preview prices at the live NAV, as convertToShares does. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_preview_nav.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> [Issue #45](#issue-audit-45) |
| [VU-UT-38a](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_preview_nav_fixed.spec#L27-L38) `utVuAPreviewWithTheListedVenueMarkedPricesAtTheLiveNav`<br>With the listed venue all marked, none pending, no entry fee, a deposit preview prices at live NAV. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_preview_nav_fixed.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-39](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_mark_first.spec#L29-L48) `utVuAPricingDoorMarksTheYieldBeforeItChargesOrPrices`<br>A deposit, mint or epoch pricing updates the valuation before it changes any fee, share or price. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_mark_first.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-40](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_marked_price.spec#L18-L32) `utVuADepositMintsAtLeastTheWholeUnitsItsNetAssetsBuy`<br>A deposit mints at least the whole share units its net assets buy at the price it mints at. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_marked_price.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VU-UT-40a](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_marked_price_deposit_fee_up_bracket.spec#L42-L62) `utVuADepositMintsAtLeastTheWholeUnitsItsNetAssetsBuyWithTheFeeRoundedUp`<br>A deposit mints at least the whole share units its net of the fee rounded up buys at its price. | <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/unit_tests_marked_price_deposit_fee_up_bracket.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-41f](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_marked_price_mint_fee_up.spec#L43-L58) `utVuAMintChargesTheGrossItsSharesCostAtTheMarkedNavWithTheFeeRoundedUp`<br>A mint charges exactly the gross its shares cost at the marked NAV, the entry fee rounded up. | <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/unit_tests_marked_price_mint_tie_alone_fee_up.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-42](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_strike_price.spec#L33-L57) `utVuAPricingStrikesItsPriceOnTheMarkedNav`<br>An epoch's price is the updated net asset value per share, rounded down. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_strike_price.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VU-UT-43a](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_new_money_fee_up.spec#L36-L49) `utVuACapitalDoorRaisesTheHoldersNavByExactlyItsNetWithTheFeeRoundedUp`<br>A deposit or mint adds exactly its USDC less the fee rounded up to the holders' NAV it prices at. | <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/unit_tests_new_money_fee_up.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-44](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_first_capital_mark.spec#L18-L31) `utVuACallSellingAnEmptyVaultItsFirstSharesLeavesThePriceAtMostTheMark`<br>A call that sells an empty vault its first shares leaves the price at or under the high water mark. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_first_capital_mark.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-45a](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_preview_pending_gain.spec#L44-L54) `utVuADepositPreviewNeverPromisesMoreSharesThanTheDepositMints`<br>With no fees and one venue at or over watermark, a deposit preview never overstates minted shares. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_preview_pending_gain.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-45b](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_preview_pending_gain.spec#L56-L66) `utVuAMintPreviewNeverAsksLessUsdcThanTheMintCharges`<br>With no fees and one venue at or over watermark, a mint preview never understates the USDC charged. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_preview_pending_gain.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-46g](./specs/vault/VifiUSDC/VifiUSDC_pricing/VifiUSDC_pricing_parity_funded_share.spec#L21-L40) `utVuAWithdrawalClaimsWithinTheFundedShareLeft`<br>A withdrawal claims the rounded-up share of its assets in its head epoch, within the funded share left. | <a href="./confs/vault/VifiUSDC/VifiUSDC_pricing/pricing_parity_funded_share.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-46h](./specs/vault/VifiUSDC/VifiUSDC_pricing/VifiUSDC_pricing_parity_funded_share.spec#L42-L57) `utVuARedemptionPaysWithinTheFundedShareLeft`<br>A redemption pays the floored share of its head epoch's obligation, within the funded share left. | <a href="./confs/vault/VifiUSDC/VifiUSDC_pricing/pricing_parity_funded_share.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-UT-48](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_time_fee_cap.spec#L13-L27) `utVuAManagementAccrualChargesAtMostTheNav`<br>With no performance fee, a fee change's management accrual never charges more than its NAV. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/unit_tests_time_fee_cap.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> [Issue #49](#issue-audit-49) |
| [VU-UT-49](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_fee_change_pause.spec#L14-L30) `utVuAFeeChangeUnderThePauseFundsNoEpoch`<br>Under the protocol pause, a fee change funds no epoch and leaves the settlement epoch where it is. | <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/unit_tests_fee_change_pause_admitted.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Issue #54](#issue-audit-54), acknowledged remainder |
| [VU-UT-54](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_request_id_nonzero.spec#L16-L23) `utVuARedemptionRequestsIdIsNeverZero`<br>A redemption request's id is never zero. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_request_id_nonzero.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### ERC4626

| Properties | Status |
|---|---|
| [ERC4626-01](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626.spec#L16-L26) `maxDepositIsZeroWhileTheProtocolIsPaused`<br>While the protocol pause holds, the vault reports that no assets can be deposited. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-02](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626.spec#L28-L38) `maxMintIsZeroWhileTheProtocolIsPaused`<br>While the protocol pause holds, the vault reports that no shares can be minted. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-03](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626.spec#L40-L50) `maxWithdrawIsZeroWhileTheProtocolIsPaused`<br>While the protocol pause holds, the vault reports that no assets can be withdrawn. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-04](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626.spec#L52-L62) `maxRedeemIsZeroWhileTheProtocolIsPaused`<br>While the protocol pause holds, the vault reports that no shares can be redeemed. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-05](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626.spec#L64-L74) `maxWithdrawNeverReverts`<br>Reading the withdrawal limit never fails. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-06](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626.spec#L76-L86) `maxRedeemNeverReverts`<br>Reading the redemption limit never fails. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-07](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626.spec#L88-L99) `depositSendsTheReturnedSharesToTheReceiver`<br>A deposit credits the receiver with exactly the shares it reports. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-08](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626.spec#L101-L115) `depositTakesExactlyTheAssetsFromTheCaller`<br>A deposit takes exactly the deposited assets from the caller. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-09](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626.spec#L117-L128) `mintSendsExactlyTheSharesToTheReceiver`<br>A mint credits the receiver with exactly the shares asked. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-10](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626.spec#L130-L144) `mintTakesTheReturnedAssetsFromTheCaller`<br>A mint takes exactly the assets it reports from the caller. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-11](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626.spec#L146-L157) `convertToSharesIsCallerAgnostic`<br>The share conversion does not depend on who asks. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-12](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626.spec#L159-L170) `convertToAssetsIsCallerAgnostic`<br>The asset conversion does not depend on who asks. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-13](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626.spec#L172-L188) `redeemPaysTheReceiverTheAssetsLessAtMostTheFriction`<br>A redemption pays its receiver the assets it reports, less at most 10 smallest USDC units. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-14](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626.spec#L190-L206) `withdrawPaysTheReceiverTheAssetsLessAtMostTheFriction`<br>A withdrawal pays its receiver the asked assets, less at most 10 smallest USDC units. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-15](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626_total_assets_answers.spec#L17-L28) `totalAssetsNeverReverts`<br>Outside a call into the protocol, reading the vault's total assets never fails. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626_total_assets_answers.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-16a](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626_max_fixed_view.spec#L37-L53) `maxDepositIsZeroWhileDepositsAreClosedOnTheFixedViews`<br>A frozen venue, an unmarked loss above the dust, a pending termination or no price closes deposits. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626_max_fixed_view.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-17a](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626_max_fixed_view.spec#L55-L71) `maxMintIsZeroWhileDepositsAreClosedOnTheFixedViews`<br>A frozen venue, an unmarked loss above the dust, a pending termination or no price closes mints. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626_max_fixed_view.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-18](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626_max_deposit_answers.spec#L30-L41) `maxDepositNeverReverts`<br>Outside a call into the protocol, reading the deposit limit never fails. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626_max_deposit_answers.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-19](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626_max_mint_answers.spec#L30-L41) `maxMintNeverReverts`<br>Outside a call into the protocol, reading the mint limit never fails. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626_max_mint_answers.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-20a](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626_max_fixed_view.spec#L73-L90) `maxDepositIsUnboundedWhileDepositsAreOpenOnTheFixedViews`<br>While deposits are open and no termination is pending, the deposit limit is unbounded. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626_max_fixed_view.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-21a](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626_max_fixed_view.spec#L92-L109) `maxMintIsUnboundedWhileDepositsAreOpenOnTheFixedViews`<br>While deposits are open and no termination is pending, the mint limit is unbounded. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626_max_fixed_view.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-22](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626_max_withdraw_bound.spec#L16-L30) `maxWithdrawNeverPassesWhatTheClaimAccepts`<br>While a request can pay, the withdrawal limit never passes what the next withdrawal accepts. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626_max_withdraw_bound.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-23](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626_convert_to_shares_answers.spec#L17-L34) `convertToSharesRevertsOnlyOnOverflow`<br>Outside a call into the protocol, the share conversion fails only on an overflow past 256 bits. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626_convert_to_shares_answers.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-24](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626_convert_to_assets_answers.spec#L17-L33) `convertToAssetsRevertsOnlyOnOverflow`<br>Outside a call into the protocol, the asset conversion fails only on an overflow past 256 bits. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626_convert_to_assets_answers.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [ERC4626-25](./specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626_max_redeem_bound.spec#L16-L29) `maxRedeemNeverPassesWhatTheClaimAccepts`<br>While a request can pay, the redemption limit never passes what the next redemption accepts. | <a href="./confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626_max_redeem_bound.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Reachability

| Properties | Status |
|---|---|
| [VU-RC-01](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability.spec#L17-L25) `rcVuADepositorCanBuyShares`<br>A depositor can buy shares at the updated valuation. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-02](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability.spec#L27-L35) `rcVuAMinterCanMintShares`<br>A minter can mint shares at the updated valuation. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-03](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability.spec#L37-L45) `rcVuAnOwnerCanRequestARedemption`<br>A share owner can file a redemption request naming who will claim it. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-04](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability.spec#L47-L58) `rcVuAStrangerCanPriceTheSettlementEpoch`<br>The settlement epoch can be priced by a caller holding no governance role. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-05](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability.spec#L60-L72) `rcVuAStrangerCanFundThePricedSettlementEpoch`<br>A priced settlement epoch can be funded by a caller holding no governance role. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-06](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability.spec#L74-L87) `rcVuAControllerCanRedeemItsFundedShare`<br>A user can redeem their funded share of an epoch. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-07](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability.spec#L89-L102) `rcVuAControllerCanWithdrawItsFundedShare`<br>A user can withdraw assets from their funded share of an epoch. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-08](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability.spec#L104-L115) `rcVuAStrangerCanClearAControllersDust`<br>A caller that is neither the user nor their operator can clear the user's dust requests. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-09](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability.spec#L117-L127) `rcVuARedemptionCanMoveSettlementOn`<br>A redemption can move settlement on to the next epoch. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-10](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability.spec#L129-L138) `rcVuTheGovernanceCanSwitchAPerformanceFeeOn`<br>With the performance fee off, a caller the governance allows can turn it on with setFees. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-12](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability.spec#L140-L151) `rcVuAHolderCanTransferSharesWhileTheProtocolIsPaused`<br>While the protocol pause holds, a holder can still transfer its shares. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-13](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability.spec#L153-L163) `rcVuAClaimCanMoveTheControllersCursorOn`<br>A redemption can move a user's claim position past a fully claimed request. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-14](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability.spec#L165-L175) `rcVuACallerCanClearAControllersDustWhileTheProtocolIsPaused`<br>While the protocol is paused, a caller can still clear a user's dust requests. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-16](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability.spec#L177-L190) `rcVuAClaimUnderAnUnmarkedLossCanZeroAnotherControllersClaim`<br>With the vault funded and a loss unrecorded, a redemption can empty another user's claim. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VU-RC-16a](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability_fixed_view.spec#L37-L51) `rcVuAClaimUnderALossAboveTheDustCanZeroAnotherControllersClaim`<br>With the vault funded and a loss above the dust unmarked, a redemption can empty another's claim. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability_fixed_view.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-17](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability.spec#L192-L202) `rcVuACallerCanOpenTheNextEpochWhileTheProtocolIsPaused`<br>While the protocol pause holds, a caller can still open the next epoch. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-18](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability.spec#L204-L213) `rcVuAnOwnerCanRequestARedemptionWhileAVenueIsFrozen`<br>While an unresponsive venue is frozen, an owner can still file a redemption request. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability_frozen.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-19](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability.spec#L215-L229) `rcVuAControllerCanRedeemWhileAVenueIsFrozen`<br>While an unresponsive venue is frozen, a user can still redeem their funded share. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability_frozen.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-20](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_vault_controller.spec#L33-L40) `rcVuRequestRedeemCanFileTheVaultAsController`<br>A redemption request can be filed with the vault itself as its claimant. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_vault_controller.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VU-RC-21](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_fee_floor_faces.spec#L61-L74) `rcVuAMintCanChargeBelowItsEntryFeeRate`<br>With no time-based fees, a mint can charge less entry fee than its rate applied to its gross. | <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/unit_tests_fee_floor_faces.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VU-RC-22](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_fee_floor_faces.spec#L76-L89) `rcVuAStrikeCanChargeBelowItsExitFeeRate`<br>Pricing an epoch can charge less exit fee than its rate applied to the gross payout. | <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/unit_tests_fee_floor_faces.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VU-RC-23](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_preview_nav.spec#L31-L39) `rcVuAPreviewWithTheVenueGainMarkedCanPromiseFewerShares`<br>With all venue gains recorded, a deposit preview can offer fewer shares than the share conversion. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_preview_nav.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VU-RC-24](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level_fee_change_mark.spec#L56-L70) `rcVuAFeeChangeCanBillTheManagementFeeBeforeAMark`<br>A fee change can bill the elapsed management fee before any valuation update. | <a href="./confs/vault/VifiUSDC/VifiUSDC_high_level/high_level_fee_change_mark.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VU-RC-25](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level_fee_change_mark.spec#L72-L88) `rcVuAFeeChangeCanBillTheOldPerformanceRateBeforeAMark`<br>Once time has passed, a fee change can bill the old performance rate before any valuation update. | <a href="./confs/vault/VifiUSDC/VifiUSDC_high_level/high_level_fee_change_mark.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VU-RC-26](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability_frozen_withdraw.spec#L19-L32) `rcVuAControllerCanWithdrawWhileAVenueIsFrozen`<br>While an unresponsive venue is frozen, a user can still withdraw from their funded share. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/reachability_frozen_withdraw.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-27](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_epoch_order.spec#L16-L37) `rcVuARetimingCanLeaveAnEpochEligibleAfterTheNextCutoff`<br>After a request opens an epoch, a retiming can leave it eligible past the next cutoff. | <a href="./confs/vault/VifiUSDC/VifiUSDC_high_level/epoch_order.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-28](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_zero_fees.spec#L19-L41) `rcVuAFeeChangeThatMovesARateLeavesTheZeroedChangeAPath`<br>After a fee change that moves the management or performance rate, its zeroed twin can go through. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_zero_fees.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-29](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_two_run_claims.spec#L48-L80) `rcVuAnotherControllersRedeemCanFollowAPaidRedeemFromOneState`<br>While idle USDC covers both claims, a redemption can pay the same after another user's. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [VU-RC-30](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_two_run_claims.spec#L82-L107) `rcVuAnotherControllersWithdrawalCanFollowAPaidWithdrawalFromOneState`<br>While idle USDC covers both claims, a withdrawal can pay the same after another user's. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [VU-RC-31](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_two_run_claims.spec#L109-L133) `rcVuARedemptionCanRunAgainAfterAPaidOneFromOneState`<br>While idle USDC covers the claim, a paid redemption can be paid again from one saved state. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [VU-RC-35](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control_families.spec#L67-L74) `rcVuWhilePausedAUserCanStillSetAnOperator`<br>While the protocol is paused, a user can still set an operator. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control_families.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-36](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control_families.spec#L76-L85) `rcVuACallerTheGovernanceRefusesCanStillRollTheOpenEpoch`<br>A caller with no governance permission can still roll the open epoch. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control_families.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-37](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control_families.spec#L87-L96) `rcVuWhileAVenueIsFrozenAHolderCanStillTransferShares`<br>While a venue is frozen, a holder can still transfer shares. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control_families.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-38a](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control_families_fixed_view.spec#L57-L66) `rcVuWhileALossAboveTheDustAwaitsItsMarkAHolderCanStillTransferShares`<br>While a loss above the dust waits to be recorded, a holder can still transfer shares. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control_families_fixed_view.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-39](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control_price_gate.spec#L54-L65) `rcVuWithNoSharesAShortValuationStillLetsAnEpochBePriced`<br>With no shares and a valuation short of debts and fees, an epoch can still be priced. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control_price_gate.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-40](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control_price_gate.spec#L67-L78) `rcVuAValuationLeavingNoEquityStillLetsAnEpochBePriced`<br>With shares live and a valuation leaving holders no equity, an epoch can still be priced. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control_price_gate.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-41](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_first_capital_mark.spec#L35-L44) `rcVuADepositCanSellAnEmptyVaultItsFirstShares`<br>A deposit can sell an empty vault its first shares. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_first_capital_mark.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-44](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_claim_friction.spec#L90-L105) `rcVuARedemptionCanBePaidWhileTheFloatAbsorbsFriction`<br>A redemption can be paid while spare cash covers a venue loss, the holders paying exactly it. | <a href="./confs/vault/VifiUSDC/VifiUSDC_high_level/claim_friction.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-47](./specs/vault/VifiUSDC/VifiUSDC_pricing/VifiUSDC_pricing_parity_accrual_doors.spec#L21-L35) `rcVuADepositWhoseAccrualBillsBothTimeFeesCanGoThrough`<br>A deposit whose accrual bills both time fees and lowers the NAV can go through. | <a href="./confs/vault/VifiUSDC/VifiUSDC_pricing/pricing_parity_accrual_doors.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VU-RC-48](./specs/vault/VifiUSDC/VifiUSDC_pricing/VifiUSDC_pricing_parity_accrual_doors.spec#L37-L51) `rcVuAMintWhoseAccrualBillsBothTimeFeesCanGoThrough`<br>A mint whose accrual bills both time fees and lowers the NAV can go through. | <a href="./confs/vault/VifiUSDC/VifiUSDC_pricing/pricing_parity_accrual_doors.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VU-RC-49](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_vault_receiver_reach.spec#L19-L26) `rcVuARedemptionToAnotherReceiverCanGoThrough`<br>A redemption claim naming a receiver other than the vault can go through. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_vault_receiver_reach.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-50](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_vault_receiver_reach.spec#L28-L35) `rcVuAWithdrawalToAnotherReceiverCanGoThrough`<br>A withdrawal claim naming a receiver other than the vault can go through. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_vault_receiver_reach.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-51](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_vault_receiver_reach.spec#L37-L44) `rcVuADepositToAnotherReceiverCanGoThrough`<br>A deposit naming a receiver other than the vault can go through. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_vault_receiver_reach.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-52](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_vault_receiver_reach.spec#L46-L53) `rcVuAMintToAnotherReceiverCanGoThrough`<br>A mint naming a receiver other than the vault can go through. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_vault_receiver_reach.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-56](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_termination_pending.spec#L80-L105) `rcVuEachPricingDoorReachesTheTerminationGate`<br>With a termination pending and its gate answering, a pricing, a deposit and a mint each reach the gate. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_termination_pending.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-57](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions_closing_release.spec#L59-L75) `rcVuAClosingRedeemReleasesARemainderToTheCore`<br>A redemption can close a priced epoch and release a remainder above zero to the core. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions_closing_release.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-58](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions_fee_booking.spec#L59-L73) `rcVuAFundingCallBooksPartOfTheFeeQueue`<br>A funding call can book part of the fee queue and leave a nonzero part queued. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions_fee_booking.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-92](./specs/vault/VifiUSDC/VifiUSDC_state/VifiUSDC_variable_transitions_priced_epoch_fields.spec#L39-L49) `rcVuARequestCanLandWhileAnEarlierEpochStandsPriced`<br>A redemption request can land in the open epoch while an earlier epoch is priced. | <a href="./confs/vault/VifiUSDC/VifiUSDC_state/variable_transitions_priced_epoch_fields.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RC-93](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_request_id_nonzero.spec#L25-L32) `rcVuARedemptionRequestCanHandBackItsId`<br>A redemption request can complete and hand back its id. | <a href="./confs/vault/VifiUSDC/VifiUSDC_unit_tests/unit_tests_request_id_nonzero.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Reverts

| Properties | Status |
|---|---|
| [VU-RV-01](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L17-L27) `rvVuDepositRefusesWhileTheProtocolIsPaused`<br>During a protocol pause the vault refuses every deposit. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-02](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L29-L39) `rvVuMintRefusesWhileTheProtocolIsPaused`<br>During a protocol pause the vault refuses every mint. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-03](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L41-L51) `rvVuRequestRedeemRefusesWhileTheProtocolIsPaused`<br>During a protocol pause the vault refuses every redemption request. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-04](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L53-L63) `rvVuFulfillEpochRefusesWhileTheProtocolIsPaused`<br>During a protocol pause the vault refuses to price an epoch. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-05](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L65-L75) `rvVuFundRefusesWhileTheProtocolIsPaused`<br>During a protocol pause the vault refuses to fund the settlement epoch. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-06](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L77-L87) `rvVuRedeemRefusesWhileTheProtocolIsPaused`<br>During a protocol pause the vault refuses every redemption claim. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-07](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L89-L99) `rvVuWithdrawRefusesWhileTheProtocolIsPaused`<br>During a protocol pause the vault refuses every withdrawal claim. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-08](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L101-L112) `rvVuTransferRefusesIffTheBalanceIsShortOrTheReceiverIsZero`<br>A share transfer fails exactly on a short balance or a zero receiver, whatever the protocol pause. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-09](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L114-L124) `rvVuSetOperatorRefusesIffTheCallerNamesItself`<br>Setting an operator is refused exactly when the caller names itself. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-10](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L126-L138) `rvVuSetFeesRefusesACallerTheGovernanceDoesNotAllow`<br>A fee change is refused for a caller the governance does not allow at once. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-11](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L140-L150) `rvVuSetFeesRefusesAnEntryFeeAboveItsCap`<br>A fee change is refused when the entry fee is above its 100 bps ceiling. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-12](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L152-L162) `rvVuSetFeesRefusesAnExitFeeAboveItsCap`<br>A fee change is refused when the exit fee is above its 100 bps ceiling. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-13](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L164-L174) `rvVuSetFeesRefusesAManagementFeeAboveItsCap`<br>A fee change is refused when the management fee is above its 200 bps ceiling. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-14](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L176-L186) `rvVuSetFeesRefusesAPerformanceFeeAboveItsCap`<br>A fee change is refused when the performance fee is above its 2000 bps ceiling. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-15](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L188-L198) `rvVuSetEpochTimingRefusesACallerTheGovernanceDoesNotAllow`<br>A retiming is refused for a caller the governance does not allow at once. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-16](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L200-L211) `rvVuSetEpochTimingRefusesACooldownOutOfRange`<br>A retiming is refused when the cooldown lies outside one to thirty days. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-17](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L213-L224) `rvVuSetEpochTimingRefusesAnEpochLengthOutOfRange`<br>A retiming is refused when the epoch length lies outside one to thirty days. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-18](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L226-L236) `rvVuSetEpochTimingRefusesACooldownLongerThanTheEpoch`<br>A retiming is refused when the cooldown is longer than the epoch length. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-19](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L238-L248) `rvVuRequestRedeemRefusesZeroShares`<br>A redemption request for zero shares is refused. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-20](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L250-L262) `rvVuRequestRedeemRefusesACallerNeitherTheOwnerNorItsOperator`<br>A redemption request is refused for a caller neither the owner of the shares nor its operator. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-21](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L264-L276) `rvVuRedeemRefusesACallerNeitherTheControllerNorItsOperator`<br>A redemption claim is refused for a caller that is neither the user nor their operator. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-22](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L278-L290) `rvVuWithdrawRefusesACallerNeitherTheControllerNorItsOperator`<br>A withdrawal claim is refused for a caller that is neither the user nor their operator. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-23](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L292-L307) `rvVuRedeemRefusesMoreThanTheClaimableShares`<br>With the oldest unclaimed epoch at the claim cursor, a redemption over its allowed shares fails. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-24](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L309-L322) `rvVuWithdrawRefusesAHeadEpochThatOwesNothing`<br>A withdrawal is refused when the user's oldest unclaimed epoch owes nothing yet. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-25](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L324-L337) `rvVuRedeemRefusesAControllerWithNothingToClaim`<br>A redemption is refused when the user has no request left that can pay. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-26](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L339-L350) `rvVuFulfillEpochRefusesAnAlreadyPricedSettlementEpoch`<br>Pricing is refused when the settlement epoch is already priced. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-27](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L352-L363) `rvVuFulfillEpochRefusesBeforeTheSettlementEpochIsEligible`<br>Pricing is refused before the settlement epoch's earliest fulfilment time. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-28](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L365-L375) `rvVuFulfillEpochRefusesWhileAVenueIsFrozen`<br>An epoch cannot be priced while an unresponsive yield venue is frozen. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-29a](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_fixed_view.spec#L37-L47) `rvVuFulfillEpochRefusesWhileALossAboveTheDustAwaitsItsMark`<br>An epoch cannot be priced while a loss above the dust waits to be recorded. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_fixed_view.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-30](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L377-L387) `rvVuDepositRefusesZeroAssets`<br>A deposit of zero assets is refused. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-31](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L389-L399) `rvVuDepositRefusesAFirstDepositBelowOneUsdc`<br>A first deposit into a vault with no shares is refused below one USDC. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-32](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L401-L411) `rvVuDepositRefusesWhileAVenueIsFrozen`<br>A deposit fails while an unresponsive yield venue is frozen. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-33](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L413-L423) `rvVuMintRefusesZeroShares`<br>A mint of zero shares is refused. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-34](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L425-L433) `rvVuPreviewRedeemRefusesEveryCall`<br>The redemption preview is refused for every caller and amount, as redemptions settle in epochs. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-35](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L435-L443) `rvVuPreviewWithdrawRefusesEveryCall`<br>The withdrawal preview is refused for every caller and amount, as withdrawals settle in epochs. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-36](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L445-L455) `rvVuMintRefusesWhileAVenueIsFrozen`<br>A mint fails while an unresponsive yield venue is frozen. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-37](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L457-L467) `rvVuDepositRefusesWhileALossAwaitsItsMark`<br>A deposit fails while a loss is waiting to be recorded. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VU-RV-37a](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_fixed_view.spec#L49-L59) `rvVuDepositRefusesWhileALossAboveTheDustAwaitsItsMark`<br>A deposit fails while a loss above the dust waits to be recorded. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_fixed_view.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-38a](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_fixed_view.spec#L61-L71) `rvVuMintRefusesWhileALossAboveTheDustAwaitsItsMark`<br>A mint fails while a loss above the dust waits to be recorded. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_fixed_view.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-39](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L469-L480) `rvVuMintRefusesAFirstMintBelowOneUsdc`<br>A first mint into a vault with no shares is refused unless it charges at least one USDC. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-40](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L482-L501) `rvVuWithdrawRefusesMoreThanTheClaimableShares`<br>With the oldest unclaimed epoch at the claim cursor, a withdrawal over its allowed shares fails. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_withdraw_refusal.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-41](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts.spec#L503-L513) `rvVuRedeemRefusesZeroShares`<br>A redemption of zero shares is refused. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-42](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_price_gate.spec#L22-L34) `rvVuFirstDepositRefusesWhileTheMarkedNavIsShortOfTheSeniorClaims`<br>A first deposit fails when the updated valuation is below the vault's debts and fees. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_price_gate.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-43](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_price_gate.spec#L36-L48) `rvVuDepositRefusesWhileTheMarkedNavLeavesTheHoldersNoEquity`<br>With shares live, a deposit fails when the new valuation leaves no equity over debts and fees. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_price_gate.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-44](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_price_gate_mint.spec#L22-L34) `rvVuFirstMintRefusesWhileTheMarkedNavIsShortOfTheSeniorClaims`<br>A first mint fails when the updated valuation is below the vault's debts and fees. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_price_gate_mint.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-45](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_price_gate_mint.spec#L36-L48) `rvVuMintRefusesWhileTheMarkedNavLeavesTheHoldersNoEquity`<br>With shares live, a mint fails when the new valuation leaves no equity over debts and fees. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_price_gate_mint.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-46](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_zero_controller.spec#L19-L29) `rvVuRequestRedeemRefusesTheZeroController`<br>A redemption request naming the zero address as its controller is refused, since nobody could claim it. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_zero_controller.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> [Known issue #334](#issue-334) |
| [VU-RV-47](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_vault_controller.spec#L19-L29) `rvVuRequestRedeemRefusesTheVaultAsController`<br>A redemption request naming the vault as its controller is refused, since no caller can claim it. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_vault_controller.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> [Issue #22](#issue-audit-22) |
| [VU-RV-48a](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_fee_change_marked.spec#L128-L148) `rvVuAFeeChangeWithinTheDepthFloorGoesThroughWithAnyRateSetToZero`<br>A fee change within the caps and the depth fee floor goes through with any of its rates set to zero. | <a href="./confs/vault/VifiUSDC/VifiUSDC_fees/fee_change_marked.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-49](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_vault_receiver.spec#L19-L33) `rvVuAClaimRefusesTheVaultAsReceiver`<br>A redemption or withdrawal claim naming the vault as its receiver is refused: no one takes that payout. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16"> → <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_vault_receiver.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> [Issue #56](#issue-audit-56) |
| [VU-RV-50](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_vault_receiver_deposit.spec#L19-L33) `rvVuADepositOrMintRefusesTheVaultAsReceiver`<br>A deposit or a mint naming the vault itself as its receiver is refused. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_vault_receiver_deposit.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-60](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_depth_fee_floor.spec#L17-L29) `rvVuSetFeesRefusesEntryPlusExitUnderTheDepthFeeFloor`<br>A fee change is refused when its entry plus exit fee is under the depth fee floor. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_depth_fee_floor.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-61](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_depth_fee_floor.spec#L31-L39) `rvVuSetFeesRefusesAllFourRatesAtZero`<br>A fee change that sets all four rates to zero is refused. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_depth_fee_floor.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-62](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_termination_pending.spec#L42-L52) `rvVuFulfillEpochRefusesWhileATerminationIsPending`<br>An epoch cannot be priced while a termination is pending. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_termination_pending.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-63](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_termination_pending.spec#L54-L64) `rvVuDepositRefusesWhileATerminationIsPending`<br>A deposit fails while a termination is pending. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_termination_pending.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-RV-64](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_termination_pending.spec#L66-L76) `rvVuMintRefusesWhileATerminationIsPending`<br>A mint fails while a termination is pending. | <a href="./confs/vault/VifiUSDC/VifiUSDC_reverts/reverts_termination_pending.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Access Control

| Properties | Status |
|---|---|
| [VU-AC-01](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control.spec#L17-L29) `acVuOnlyTheGovernanceChangesTheEntryFee`<br>The entry fee changes only in a call the governance allows. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-AC-02](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control.spec#L31-L43) `acVuOnlyTheGovernanceChangesTheExitFee`<br>The exit fee changes only in a call the governance allows. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-AC-03](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control.spec#L45-L58) `acVuOnlyTheGovernanceChangesTheManagementFee`<br>The management fee changes only in a call the governance allows. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-AC-04](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control.spec#L60-L73) `acVuOnlyTheGovernanceChangesThePerformanceFee`<br>The performance fee changes only in a call the governance allows. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-AC-05](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control.spec#L75-L87) `acVuOnlyTheGovernanceChangesTheCooldown`<br>The cooldown changes only in a call the governance allows. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-AC-06](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control.spec#L89-L102) `acVuOnlyTheGovernanceChangesTheEpochLength`<br>The epoch length changes only in a call the governance allows. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-AC-07](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control.spec#L104-L118) `acVuOnlyTheControllerOrItsOperatorIsPaidItsClaim`<br>A user's claim in an epoch is paid out only in a call by that user or their operator. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-AC-08](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control.spec#L120-L134) `acVuOnlyTheOwnerOrItsOperatorEscrowsItsShares`<br>An owner's shares go into a redemption request only in a call by that owner or their operator. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-AC-09](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control.spec#L136-L147) `acVuOnlyAControllerSetsItsOwnOperators`<br>A user's operator approvals change only in a call by that user. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-AC-10](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control.spec#L149-L164) `acVuOnlyTheHolderOrItsDelegatesLowerItsShares`<br>★ Save vault escrow, a holder's shares fall only in a call by it, its approved spender or operator. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-AC-11](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control_families.spec#L20-L33) `acVuWhileThePauseHoldsOnlyTheExemptDoorsComplete`<br>Under the protocol pause, only transfers, approvals, operators, dust, rolls and settings go through. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control_families.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-AC-12](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control_families.spec#L35-L47) `acVuACallerTheGovernanceRefusesCompletesOnlyAnUngatedDoor`<br>A caller the governance does not allow completes no fee change, retiming or other gated call. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control_families.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VU-AC-13](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control_families.spec#L49-L63) `acVuWhileAVenueIsFrozenNoCallSellsSharesOrPricesAnEpoch`<br>While a venue is frozen, no call sells shares or prices an epoch. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control_families.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-AC-14a](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control_families_fixed_view.spec#L38-L53) `acVuWhileALossAboveTheDustAwaitsItsMarkNoCallSellsSharesOrPricesAnEpoch`<br>While a loss above the dust waits to be recorded, no call sells shares or prices an epoch. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control_families_fixed_view.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-AC-15](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control_price_gate.spec#L24-L36) `acVuAShortValuationSellsAnEmptyVaultNoShares`<br>After a valuation update leaves an empty vault short of its debts and fees, no call sells it shares. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control_price_gate.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VU-AC-16](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_access_control_price_gate.spec#L38-L50) `acVuAValuationLeavingNoEquitySellsNoMoreShares`<br>After a valuation update leaves holders no equity over debts and fees, no call sells more shares. | <a href="./confs/vault/VifiUSDC/VifiUSDC_access_and_reach/access_control_price_gate.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

### ViFiFactory

- **Scope**
  - Currency creation and the seed view
  - The core a record store, any record
- **Models**
  - ssAMMHook model: two frozen scales free per hook
  - Each scale at most 2^64 minus one
- **Premises**
  - NGN-point narrowed confs: gate rate 1,329 only

#### Unit Tests

| Properties | Status |
|---|---|
| [VF-UT-01](./specs/ViFiFactory/ViFiFactory_properties.spec#L7-L26) `utVfSeedFiatIsConstructOverTheRecordsFields`<br>The seed's fiat is construct's figure over the record's provision in WAD, rate, premium and buffer. | <a href="./confs/ViFiFactory/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VF-UT-02](./specs/ViFiFactory/ViFiFactory_properties.spec#L28-L42) `utVfSeedRwaFiatIsTheFiatInTheLegsScaleRoundedUp`<br>The seed's rwaFiat is its fiat in the rwaFiat token's frozen scale, rounded up. | <a href="./confs/ViFiFactory/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VF-UT-03](./specs/ViFiFactory/ViFiFactory_create_currency_ngn_point.spec#L9-L16) `utVfACompletedCreationAtTheNgnPointTookTheOracleGate`<br>A completed createCurrency at the NGN point took the OracleGate as its rate source. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> [Issue #14](#issue-audit-14) |
| [VF-UT-03a](./specs/ViFiFactory/ViFiFactory_create_currency_ngn_point_gate_refused.spec#L9-L18) `utVfACreationAtTheNgnPointWithAnotherRateSourceIsRefused`<br>At the NGN point, a creation that names a rate source other than the OracleGate never completes. | <a href="./confs/ViFiFactory/create_currency_ngn_point_gate_refused.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VF-UT-04](./specs/ViFiFactory/ViFiFactory_create_currency_ngn_point.spec#L18-L25) `utVfACompletedCreationAtTheNgnPointTookTheSignedAmplification`<br>A completed createCurrency at the NGN point took a hook whose amplification is the signed one. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <a href="./confs/ViFiFactory/create_currency_ngn_point.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> [Issue #43](#issue-audit-43) |
| [VF-UT-04b](./specs/ViFiFactory/ViFiFactory_create_currency_ngn_point_refused_replay.spec#L8-L18) `utVfTheReplayedNgnChecksRefuseAHookOfAnotherAmplification`<br>At the NGN point, createCurrency's checks, replayed, refuse a hook not of the signed amplification. | <a href="./confs/ViFiFactory/create_currency_ngn_point_refused_replay.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VF-UT-04c](./specs/ViFiFactory/ViFiFactory_create_currency_code_hash.spec#L15-L23) `utVfACompletedCreationAtTheNgnPointReadTheSignedAmplification`<br>A completed createCurrency at the NGN point read the signed amplification off its ssAMM hook. | <a href="./confs/ViFiFactory/create_currency_code_hash_genesis_rate.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VF-UT-05](./specs/ViFiFactory/ViFiFactory_create_currency_code_hash.spec#L5-L13) `utVfACompletedCreationAtTheNgnPointReadTheVarqHookCodeHash`<br>A completed createCurrency at the NGN point read the VARQ hook's code hash. | <img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> → <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> [Known issue #278](#issue-278) |
| [VF-UT-06](./specs/ViFiFactory/ViFiFactory_create_currency_ngn_point_gate_checks.spec#L11-L21) `utVfACompletedCreationAtTheNgnPointFoundTheGateFreshAndBound`<br>A completed createCurrency at the NGN point found the gate's rate fresh and its proof request bound. | <a href="./confs/ViFiFactory/create_currency_ngn_point_gate_checks_genesis_rate.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [VF-UT-07](./specs/ViFiFactory/ViFiFactory_create_currency_ngn_point_id_genesis_rate_run.spec#L28-L36) `utVfACompletedCreationAtTheNgnPointReturnsTheHashOfItsName`<br>With the gate serving the config's genesis rate, a completed createCurrency at the NGN point returns the keccak256 hash of its name as its id. | <a href="./confs/ViFiFactory/create_currency_ngn_point_id_genesis_rate.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |

#### Reachability

| Properties | Status |
|---|---|
| [VF-RC-01](./specs/ViFiFactory/ViFiFactory_properties.spec#L46-L59) `rcVfASeedRoundsItsRwaFiatUp`<br>A seed can round its rwaFiat up, strictly above the fiat's value. | <a href="./confs/ViFiFactory/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VF-RC-02](./specs/ViFiFactory/ViFiFactory_create_currency_ngn_point.spec#L29-L36) `rcVfCreateCurrencyCanReturnAtTheNgnPoint`<br>CreateCurrency can return at the NGN point. | <a href="./confs/ViFiFactory/create_currency_ngn_point_reach.conf"><img src="./assets/status/timeout.svg" alt="⏱️" title="Timeout" width="16" height="16"></a> |
| [VF-RC-02a](./specs/ViFiFactory/ViFiFactory_create_currency_ngn_point_refused_replay.spec#L22-L29) `rcVfTheReplayedNgnChecksCanPass`<br>At the NGN point, createCurrency's checks, replayed, can pass. | <a href="./confs/ViFiFactory/create_currency_ngn_point_refused_replay.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VF-RC-03](./specs/ViFiFactory/ViFiFactory_create_currency_code_hash.spec#L27-L34) `rcVfCreateCurrencyCanReturnAtTheNgnPointWhereCodeHashReadsAreMarked`<br>CreateCurrency can return at the NGN point while every code hash read is recorded. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |
| [VF-RC-04](./specs/ViFiFactory/ViFiFactory_create_currency_lock.spec#L62-L71) `rcVfCreateCurrencyPassesALockOfNinetyDays`<br>CreateCurrency's replayed checks let a 90-day commitment lock past the lock check. | <a href="./confs/ViFiFactory/create_currency_lock.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [VF-RC-05](./specs/ViFiFactory/ViFiFactory_create_currency_ngn_point_gate_checks.spec#L25-L32) `rcVfCreateCurrencyCanReturnAtTheNgnPointWithTheGatesOwnChecks`<br>CreateCurrency can return at the NGN point with the gate's own staleness and binding answers. | <a href="./confs/ViFiFactory/create_currency_ngn_point_gate_checks_genesis_rate.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |

### VifiGovernance

- **Scope**
  - The deployment's wiring, checked at deployment only
  - execute, multicall, updateAuthority outside parametric rules
  - Accounts only, not the manager relaying a call
  - Each binder's table read after its run
  - AccessManager's own relay and queue outside claims
- **Bounds**
  - Loops up to 5 iterations
  - Scheduled calldata hashed up to 896 bytes

#### Valid State

| Properties | Status |
|---|---|
| [GV-VS-01](./specs/VifiGovernance/VifiGovernance_properties.spec#L8-L13) `vsGvTheDeployedRoleTree`<br>At deployment the Admin heads the Owner and the Guardian, the Owner the Curator and the Allocator. | <a href="./confs/VifiGovernance/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GV-VS-02](./specs/VifiGovernance/VifiGovernance_properties.spec#L15-L21) `vsGvTheDeployedGuardians`<br>At deployment the Guardian guards the Curator's and the Allocator's operations, the Admin the rest. | <a href="./confs/VifiGovernance/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GV-VS-03](./specs/VifiGovernance/VifiGovernance_properties.spec#L23-L28) `vsGvOnlyTheCuratorCarriesAnExecutionDelay`<br>At deployment only the Curator's appointee carries an execution delay, the one configured. | <a href="./confs/VifiGovernance/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GV-VS-04](./specs/VifiGovernance/VifiGovernance_properties.spec#L30-L35) `vsGvTheRolesShareTheGrantDelayAfterTheSetback`<br>At deployment the five roles share the configured grant delay, in force once the setback passes. | <a href="./confs/VifiGovernance/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GV-VS-05](./specs/VifiGovernance/VifiGovernance_properties.spec#L37-L42) `vsGvNoRoleBelowTheAdminGoesToTheZeroAddress`<br>At deployment the zero address holds none of the four roles below the Admin. | <a href="./confs/VifiGovernance/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GV-VS-06](./specs/VifiGovernance/VifiGovernance_properties.spec#L44-L48) `vsGvTheExecutionWindowIsAboveZeroAndAtMostSevenDays`<br>The execution window is above zero and at most seven days. | <a href="./confs/VifiGovernance/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Variable Transitions

| Properties | Status |
|---|---|
| [GV-VT-01](./specs/VifiGovernance/VifiGovernance_properties.spec#L52-L71) `vtGvABoundFlagRisesOnlyInItsBinderAndNeverFalls`<br>★ A bound flag is raised only by its own binding, and no call lowers it. | <a href="./confs/VifiGovernance/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GV-VT-02](./specs/VifiGovernance/VifiGovernance_properties_last_admin.spec#L9-L25) `vtGvTheOnlyAdminGrantSurvivesEveryCall`<br>When one account holds the only ADMIN_ROLE grant, no call takes it away. | <a href="./confs/VifiGovernance/properties_last_admin.conf"><img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"></a> [Issue #54](#issue-audit-54), acknowledged remainder |

#### Unit Tests

| Properties | Status |
|---|---|
| [GV-UT-01](./specs/VifiGovernance/VifiGovernance_properties.spec#L75-L103) `utGvTheCoresBinderWritesItsTable`<br>Binding the protocol sets its flag and maps each of its fifteen functions to its role. | <a href="./confs/VifiGovernance/properties.conf"><img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"></a> |
| [GV-UT-01a](./specs/VifiGovernance/VifiGovernance_properties_otc_prices.spec#L16-L45) `utGvTheCoresBinderWritesItsFixedTable`<br>Binding the fixed protocol sets its flag and maps each of its sixteen functions to its role. | <a href="./confs/VifiGovernance/properties_otc_prices.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GV-UT-02](./specs/VifiGovernance/VifiGovernance_properties.spec#L105-L118) `utGvTheKeepersBinderWritesItsTable`<br>Binding the keeper sets its flag and maps creation and depth moves to their roles. | <a href="./confs/VifiGovernance/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GV-UT-03](./specs/VifiGovernance/VifiGovernance_properties.spec#L120-L130) `utGvTheVaultsBinderWritesItsTable`<br>Binding the vault sets its flag and maps its fee and epoch settings to their roles. | <a href="./confs/VifiGovernance/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GV-UT-04](./specs/VifiGovernance/VifiGovernance_properties.spec#L132-L142) `utGvIsCuratorAnswersCuratorMembership`<br>The Curator check answers whether the account holds the Curator role, and nothing else. | <a href="./confs/VifiGovernance/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GV-UT-05](./specs/VifiGovernance/VifiGovernance_properties.spec#L144-L187) `utGvAnAccountOutsideARoleCannotCallItsDoors`<br>Once the protocol is bound, an account outside a role can neither call nor schedule its functions. | <a href="./confs/VifiGovernance/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Reachability

| Properties | Status |
|---|---|
| [GV-RC-01](./specs/VifiGovernance/VifiGovernance_properties.spec#L229-L237) `rcGvTheCoresBinderRuns`<br>The protocol can be bound. | <a href="./confs/VifiGovernance/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GV-RC-02](./specs/VifiGovernance/VifiGovernance_properties.spec#L239-L247) `rcGvTheKeepersBinderRuns`<br>The keeper can be bound. | <a href="./confs/VifiGovernance/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GV-RC-03](./specs/VifiGovernance/VifiGovernance_properties.spec#L249-L257) `rcGvTheVaultsBinderRuns`<br>The vault can be bound. | <a href="./confs/VifiGovernance/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GV-RC-04](./specs/VifiGovernance/VifiGovernance_properties_last_admin.spec#L29-L43) `rcGvTheOnlyAdminCanRenounceItsGrant`<br>The account holding the only ADMIN_ROLE grant can renounce it, leaving no Admin. | <a href="./confs/VifiGovernance/properties_last_admin.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Reverts

| Properties | Status |
|---|---|
| [GV-RV-01](./specs/VifiGovernance/VifiGovernance_properties.spec#L191-L201) `rvGvTheCoresBinderRunsOnce`<br>Once the protocol is bound, binding it again fails. | <a href="./confs/VifiGovernance/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GV-RV-02](./specs/VifiGovernance/VifiGovernance_properties.spec#L203-L213) `rvGvTheKeepersBinderRunsOnce`<br>Once the keeper is bound, binding it again fails. | <a href="./confs/VifiGovernance/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [GV-RV-03](./specs/VifiGovernance/VifiGovernance_properties.spec#L215-L225) `rvGvTheVaultsBinderRunsOnce`<br>Once the vault is bound, binding it again fails. | <a href="./confs/VifiGovernance/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

### SplitLeg

- **Premises**
  - OpenZeppelin leg ledger: supply equals balances
  - The zero address holds nothing

#### Variable Transitions

| Properties | Status |
|---|---|
| [SL-VT-01](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L8-L30) `vtSlBalanceFallsOnlyByItsHoldersMoveASpendOrACoreBurn`<br>★ A token balance falls only by its holder's transfer, an allowed transferFrom or a protocol burn. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-VT-02](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L32-L49) `vtSlBalanceRisesOnlyByATransferOrACoreMint`<br>A holder's token balance rises only by a transfer, a transferFrom or a mint by the protocol. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-VT-03](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L51-L65) `vtSlSupplyMovesOnlyByMintOrBurn`<br>Only a mint or a burn changes the token's total supply. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-VT-04](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L67-L81) `vtSlAllowanceRisesOnlyThroughApprove`<br>An allowance on the token rises only through approve. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-VT-05](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L83-L101) `vtSlAllowanceFallsOnlyByItsOwnerOrItsSpender`<br>An allowance on the token falls only by its owner's approve or by its spender's transferFrom. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Unit Tests

| Properties | Status |
|---|---|
| [SL-UT-01](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L105-L110) `utSlDecimalsAreEighteen`<br>The token reports 18 decimals. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-UT-02](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L112-L123) `utSlMintCreditsTheReceiverByTheAmount`<br>A mint of the token credits the receiver with exactly the minted amount. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-UT-03](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L125-L136) `utSlMintRaisesTheSupplyByTheAmount`<br>A mint of the token raises its total supply by exactly the minted amount. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-UT-04](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L138-L149) `utSlMintMovesNoOtherBalance`<br>A mint of the token moves no balance but the receiver's. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-UT-05](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L151-L162) `utSlBurnDebitsTheHolderByTheAmount`<br>A burn of the token debits the holder by exactly the burnt amount. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-UT-06](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L164-L175) `utSlBurnLowersTheSupplyByTheAmount`<br>A burn of the token lowers its total supply by exactly the burnt amount. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-UT-07](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L177-L188) `utSlBurnMovesNoOtherBalance`<br>A burn of the token moves no balance but the holder's. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-UT-08](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L190-L201) `utSlBurnLeavesEveryAllowanceUnchanged`<br>A burn of the token leaves every allowance as it was. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-UT-09](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L203-L215) `utSlTransferMovesNoThirdPartyBalance`<br>A transfer of the token moves no balance but the sender's and the receiver's. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-UT-10](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L217-L229) `utSlTransferFromMovesNoThirdPartyBalance`<br>A transferFrom of the token moves no balance but the holder's and the receiver's. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-UT-11](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L231-L243) `utSlTransferFromKeepsAnUnlimitedAllowance`<br>A transferFrom of the token never spends an unlimited allowance. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

#### Reverts

| Properties | Status |
|---|---|
| [SL-RV-01](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L247-L263) `rvSlMintFailsOnlyForAStrangerAZeroReceiverAnOverflowOrEther`<br>Only a non-protocol caller, a zero receiver, an overflowing supply or sent ether makes a mint fail. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-RV-02](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L265-L281) `rvSlBurnFailsOnlyForAStrangerAZeroHolderAShortBalanceOrEther`<br>A burn fails only for a non-protocol caller, a zero holder, a short balance or ether. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-RV-03](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L283-L293) `rvSlMintRefusesAStranger`<br>A mint of the token refuses every caller but the protocol. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-RV-04](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L295-L305) `rvSlBurnRefusesAStranger`<br>A burn of the token refuses every caller but the protocol. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-RV-05](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L342-L358) `rvSlTransferFailsOnlyForAShortBalanceAZeroReceiverOrEther`<br>A transfer fails only for a short balance, a zero receiver or ether. | <a href="./confs/tokens/SplitLeg/properties_transfer.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-RV-06](./specs/tokens/SplitLeg/SplitLeg_properties_transfer_from.spec#L6-L26) `rvSlTransferFromFailsOnlyForAShortBalanceAShortAllowanceAZeroAccountOrEther`<br>A transferFrom fails only for a short balance or allowance, a zero holder or receiver, or ether. | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> |

#### Access Control

| Properties | Status |
|---|---|
| [SL-AC-01](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L309-L322) `acSlSupplyMovesOnlyWhenTheCoreCalls`<br>★ The token's total supply moves only when the protocol calls. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |
| [SL-AC-02](./specs/tokens/SplitLeg/SplitLeg_properties.spec#L324-L338) `acSlAllowanceRisesOnlyWhenItsOwnerCalls`<br>An allowance on the token rises only when its owner calls. | <a href="./confs/tokens/SplitLeg/properties.conf"><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"></a> |

---

## Real Issues

The issues in this section were found by the auditors or are listed by the protocol team as known. Each is proved here by a rule that fails on the audited code; the rule is shown under its entry. It is important to prove the fixes the same way: when a fix lands, the same rule is re-run on the fixed code and must pass.

<a id="issue-audit-2"></a>

### `MetaVifi::_mintLegs` prices a whole depth addition at the pre-trade funding rate, so a large addition can carry the protocol rate past the oracle rate ([issue #2](https://github.com/Cyfrin/audit-2026-10-vifi/issues/2))

Failing rule: [MV-UT-138](./specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_mint_step_rate_crossing.spec#L8-L24). Known issue, [issue #2](https://github.com/Cyfrin/audit-2026-10-vifi/issues/2).

`MetaVifi::_mintLegs` (src/MetaVifi.sol:1156-1171) sizes a depth addition's redemption leg with `VARQMath::fundedR` (src/math/VARQMath.sol:27-31), which prices the whole addition at the funding rate, the protocol over the oracle rate, read from the pre-trade supplies (src/lib/CoreLib.sol:65-76). Below the oracle rate, an addition larger than the redemption supply is issued too few redemption tokens to hold the protocol rate at the oracle rate, short by the part above that supply times the rate's gap. The counterexample's funding rate is a degenerate 3e-18, which the code admits (`CoreLib::lambda` has no floor) and no deployment holds: 2 raw USDC (2e12 in the 18-decimal books) against a redemption supply of 2e-18 tokens issue no redemption token, about 2e-6 tokens short of the one-unit bound. At held values MV-UT-138's read finds the pricing carrying the protocol rate 3.57% past the oracle rate.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-UT-138: a mint from below the oracle rate never carries the protocol rate past it, but for its legs' floors.
// NOTE: On the mint step, the one supply move an expansion makes.
rule utMvAMintFromBelowTheOracleRateNeverCarriesTheProtocolRatePastIt(env e, bytes32 id, uint256 usdcIn) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency, whose supplies the rule reads");
    mathint rate = ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id];
    mathint fiatBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];

    _MetaVifi.mintLegsStep(e, id, usdcIn);

    mathint fiatAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    assert(fiatBefore * 10^18 < rate * redemptionBefore
        => fiatAfter * 10^18 <= rate * (redemptionAfter + 1) + usdcIn * 10^12 * (10^18 + rate) / 10^18,
        "from below the rate a mint never ends past it");
}
```

<a id="fixed-issue-audit-2"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed, within a limit: from the core's valid states, not all yet proved on the fixed code. Confirmed by [`MV-UT-138a`](./specs/MetaVifi/MetaVifi_high_level_expansion/MetaVifi_high_level_mint_step_rate_held_size_point.spec#L8-L32).

<a id="issue-audit-5"></a>

### `OracleGate::poke` measures each print against the last accepted rate under a band capped at 25%, so a source step above the cap is adopted by no retune ([issue #5](https://github.com/Cyfrin/audit-2026-10-vifi/issues/5))

Failing rule: [OG-RC-16](./specs/oracle/OracleGate/OracleGate_properties_band_cap.spec#L12-L33). Known issue, [issue #5](https://github.com/Cyfrin/audit-2026-10-vifi/issues/5).

`OracleGate::poke` rejects a print as `DEVIATION` when its distance from `acceptedRate` exceeds `acceptedRate * bandBps / BPS`, and `acceptedRate` changes only when a print passes. `OracleGateStorage::_validateGuard` holds `bandBps` at or below `OracleGateStorage::BAND_BPS_MAX`, 2500 bps. Once the bound source reports a rate more than 25% from the anchor, each fresh print of it is rejected at the widest legal guard, and that source cannot move the anchor while it stays there. Not established by this rule: that no other external function moves the anchor, and what a stuck feed costs: the currency turns stale after `tauStale`, `CoreLib::lambda` returns 1 and the OTC paths return `(0, 0)`.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// OG-RC-16: a print more than BAND_BPS_MAX from the served rate can be accepted by a later poke after a retune.
rule rcOgAPrintPastTheBandCapCanBeAcceptedAfterARetune(env e1, env e2, DataTypes.OracleGuardParams limits) {
    setupOracleGateValidState(e1);
    require(e2.block.timestamp >= e1.block.timestamp, "SCOPE: the second poke runs no earlier than the first");
    mathint printRate = ogPrintRate();

    bool accepted1; uint256 rate1; DataTypes.RejectReason reason1;
    accepted1, rate1, reason1 = _OracleGate.poke(e1, ghostOgCurrencyId);

    _OracleGate.setGuard(e1, ghostOgCurrencyId, limits);

    // The step is measured from the rate served when the second poke runs, the rate that poke judges the print by.
    mathint anchor = _OracleGate.rate(e2, ghostOgCurrencyId);
    mathint deviation = printRate > anchor ? printRate - anchor : anchor - printRate;

    bool accepted2; uint256 rate2; DataTypes.RejectReason reason2;
    accepted2, rate2, reason2 = _OracleGate.poke(e2, ghostOgCurrencyId);

    satisfy(reason1 == DataTypes.RejectReason.DEVIATION && accepted2 && to_mathint(rate2) == printRate
        && deviation > anchor * _OracleGate.BAND_BPS_MAX() / BPS_OG_CVL(),
        "a print past the band cap gets in after a retune");
}
```

<a id="fixed-issue-audit-5"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed, within a limit: shown by one witness: the Curator's reset serves a fresh print past the band cap. Confirmed by [`OG-RC-20`](./specs/oracle/OracleGate/OracleGate_properties_reset_anchor_fixed.spec#L16-L33).

<a id="issue-audit-8"></a>

### `ssAMMHook::_getUnspecifiedAmount` prices swaps with no termination check, so FT holders keep selling into the Guarantors' rwaFiat at about par after the rate lock ([issue #8](https://github.com/Cyfrin/audit-2026-10-vifi/issues/8))

Failing rule: [MS-RV-06](./specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_swap_refusal.spec#L9-L22). Known issue, [issue #8](https://github.com/Cyfrin/audit-2026-10-vifi/issues/8).

`ssAMMHook::_getUnspecifiedAmount` quotes a swap against the hook's reserve ledger, writes the new reserves and calls `MetaVifi::syncTheta`; it does not read the `terminated` flag, and `TerminationLib::_syncTheta` returns early on a terminated currency instead of refusing. After termination each FT redeems for `1/lockedD` USD through `MetaVifi::claimFiat`, and the ssAMM still swaps FT for rwaFiat near 1:1, so a permissionless FT holder can sell FT for rwaFiat worth more than the claim. The Guarantors hold only an in-kind claim on the book as it stands, so the difference comes out of them. Not established by this rule: that the swap's price leaves the Guarantors short, its size (about 3.4% of the swapped FT's value in the issue's configuration), and the reverse swap of an impaired rwaFiat into the book's FT.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MS-RV-06: the hook refuses a stable swap of a non-zero amount on a terminated currency.
rule rvMsAStableSwapRefusesATerminatedCurrency(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    setupMetaVifiLinkedssAMMHookCallKey(key);

    bool terminated = ghostMvOneCurrencyTerminated;

    _ssAMMHook.beforeSwap@withrevert(e, sender, key, params, hookData);
    bool reverted = lastReverted;

    assert(terminated && params.amountSpecified != 0 => reverted, "no priced swap passes after the termination");
}
```

<a id="fixed-issue-audit-8"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed, within a limit: from states that keep the pool-linked valid state, not yet proved on the fixed code.

<a id="issue-audit-10"></a>

### `MetaVifi::_forceTermination` reads the spot-priced `AirlockLib::liquidCapacity`, so a same-transaction expansion lets a permissionless mark terminate a currency the vpAMM depth could cover ([issue #10](https://github.com/Cyfrin/audit-2026-10-vifi/issues/10))

Failing rule: [MV-UT-151a](./specs/MetaVifi/MetaVifi_high_level_depth/MetaVifi_high_level_capacity_genesis_point.spec#L6-L31). Known issue, [issue #10](https://github.com/Cyfrin/audit-2026-10-vifi/issues/10).

`MetaVifi::_raise` sizes a forced realization and `MetaVifi::_forceTermination` decides a close from `AirlockLib::liquidCapacity`, whose pool leg is the parked-fiat budget over the gap between the protocol rate and the vpAMM's slot0 price. An expansion sells newly minted RT into the pool, lowers that price and widens the gap while the parked books stay put, so the capacity falls although no value left the protocol, and a permissionless mark in a later lock of the same transaction can close a currency its honest depth covered. In the counterexample, at the genesis point one RT sold lowers the capacity from 38947368421 to 38947286429 USDC units. Not established by these rules: the close itself after the fall, and the raise's pro-rata shift across currencies.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-UT-151a: at the genesis point a lower pool price never lowers a live currency's capacity beyond one unit.
// NOTE: The genesis legs' books, the price moved to v4's next after one RT sold.
rule utMvALowerPoolPriceNeverLowersTheCapacityAtTheGenesisPoint(env e, bytes32 id) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SAFE: binds the currency the one-currency books mirror");
    mvPinRegistrationPointLiveRate(e);
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: TickMath's own full-range prices, a ghost here");
    mvDepthNavPointPinTheBooks();
    require(ghostMvOneCurrencyZR256 == 0, "UNSAFE: no RT parked, the position holds the whole supply");
    require(ghostOptimalR(13954500000000000000022161, 49999999999999999977846, 3322499999999999999977839,
        1329000000000000000000) == 9884033678782713277022, "PROVED: exitMathSizesTheGenesisPointExitAtRest");
    require(ghostOptimalR(13954566448671026579490572, 50000999999999999977846, 3322433551328973420509428,
        1329000000000000000000) == 9884105752808818646872, "PROVED: exitMathSizesTheGenesisPointExitOneRtSold");
    address pm = _MetaVifi.poolManager();
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    uint256 before = _MetaVifi.liquidCapacity(e, id);

    ghostPoolManagerSqrtPriceX96[pm][pid] = SQRT_PRICE_AFTER_ONE_RT_SOLD();
    uint256 after = _MetaVifi.liquidCapacity(e, id);

    assert(after + 1 >= before, "a lower pool price never lowers the capacity beyond one unit");
}
```

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Fails on the acknowledged remainder of issue #10: `AirlockLib::liquidCapacity` still falls with the pool's spot price, and, as the team states, the raise still splits a loss between currencies by it. The fixed part: forced termination is now decided on the vault's exit-value equity.

<a id="issue-audit-11"></a>

### `OracleZk::publishRate` never binds a claim's epoch to the verifier's current epoch, so a retired witness set keeps signing prints the gate is handed ([issue #11](https://github.com/Cyfrin/audit-2026-10-vifi/issues/11))

Failing rule: [OZ-RV-14](./specs/oracle/OracleZk/OracleZk_properties_claim_epoch.spec#L22-L35). Known issue, [issue #11](https://github.com/Cyfrin/audit-2026-10-vifi/issues/11).

`OracleZk::publishRate` reads only `proof.signedClaim.claim.timestampS` from the signed claim and passes the whole proof, including `claim.epoch`, to the bound verifier, and the deployed Reclaim verifier on Base picks the signing witnesses from whichever epoch the claim names. Reclaim's remedy for a leaked witness key is `addNewEpoch` with a new witness set; for ViFi it changes nothing: the holder of the retired key signs a claim that names the old epoch, `publishRate` stores that print and `OracleGate::poke` judges it like any proven print. On Base the verifier has one epoch with one witness and `minimumWitnessesForClaimCreation` of 1, so a single retired key is enough. Not established by this rule: that a deployed verifier accepts such a claim, that the gate accepts the print, and how far such prints move the rate (up to about 28% per window under the shipped guard, in the issue).

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// OZ-RV-14: publishRate refuses a proof whose claim names an epoch other than its verifier's current one.
rule rvOzPublishRateRefusesAClaimOfAnotherEpoch(env e, bytes proof) {
    setupOracleZkValidState(e);
    require(ghostOzProofRequestVerifier == _ReclaimVerifierEpochStub, "SCOPE: the bound verifier is the epoch stub");

    uint256 callsBefore = _ReclaimVerifierEpochStub.calls();

    _OracleZk.publishRate@withrevert(e, ghostOzCurrencyId, proof);
    bool reverted = lastReverted;

    bool asked = _ReclaimVerifierEpochStub.calls() != callsBefore;
    assert(asked && _ReclaimVerifierEpochStub.lastEpoch() != _ReclaimVerifierEpochStub.currentEpoch() => reverted,
        "a claim of another epoch than the verifier's is refused");
}
```

<img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Passed after the fixes; the fix is not confirmed yet.

<a id="issue-audit-12"></a>

### `BaseAYCAdapter::withdrawExact` cuts the cost basis against the ceiling-capped value, so a full pull zeroes it and strands venue value above the gain ceiling ([issue #12](https://github.com/Cyfrin/audit-2026-10-vifi/issues/12))

Failing rules: [SA-UT-10](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate.spec#L13-L23), [EA-UT-11](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_basis.spec#L16-L26). Known issue, [issue #12](https://github.com/Cyfrin/audit-2026-10-vifi/issues/12).

`BaseAYCAdapter::valuationInUSDC` returns the lesser of the gross value and `BaseAYCAdapterStorage::principal` plus `maxGainBps` of it, and 0 when the basis is 0; `AycLib::fund` sizes each pull at that capped value, and when the pull equals it `BaseAYCAdapter::withdrawExact` sets `principal` to 0. The adapter still holds the gross value minus the ceiling, but `valuationInUSDC` now reads 0 and `AycLib::fund` skips the venue. At 2_000 bps, a position worth 125,000e6 on a 100,000e6 basis pays 120,000e6 on a full pull and leaves 5,000e6 behind. Not established by these rules: the delisting that lets the venue leave the registry with that value inside.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// SA-UT-10: a pull of at least the sUSDS venue's valuation that zeroes its basis leaves no sUSDS of value.
rule utAySusdsAPullThatZeroesTheBasisLeavesNoSusdsOfValue(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);
    requireASusdsPullOfAtLeastTheValuation(e, usdcOut);

    _SusdsAdapter.withdrawExact(e, usdcOut, to);
    mathint grossAfter = grossValueOfTheAdaptersSusds(e);

    assert(ghostAyPrincipal256 == 0 => grossAfter == 0,
        "the sUSDS left once the basis is cut to zero is worth nothing at PSM3's rate");
}

// EA-UT-11: a pull of at least an AYC venue's valuation that zeroes its basis leaves its shares worth nothing.
rule utAyAPullThatZeroesTheBasisLeavesTheSharesWorthNothing(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);
    requireAPullOfAtLeastTheValuation(e, usdcOut);

    _ERC4626Adapter.withdrawExact(e, usdcOut, to);
    mathint grossAfter = grossValueOfTheAdaptersShares();

    assert(ghostAyPrincipal256 == 0 => grossAfter == 0,
        "the shares left once the basis is cut to zero are worth nothing");
}
```

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Issue #12 is partially resolved, and each rule says where it fails:

- [`SA-UT-10`](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate.spec#L13-L23): acknowledged remainder. A full pull at the gain ceiling still cuts the basis to zero and leaves the value above the ceiling in the venue, uncounted until a delisting sweeps it to the core.
- [`EA-UT-11`](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_basis.spec#L16-L26): the same acknowledged remainder on an ERC-4626 venue. The shares above the ceiling stay in the venue after the basis is cut to zero.
- [`EA-UT-13`](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_sweep.spec#L18-L26): a limit of the fix, not an acknowledged remainder. The sweep the fix adds reverts for a vault whose preview refuses the leftover shares; the delisting itself goes through when the sweep reverts with return data, and the shares stay in the adapter.

<a id="issue-audit-14"></a>

### `ViFiFactory::createCurrency` admits any contract as a currency's rate source, so a Curator-named source bypasses the `OracleGate` band, move budget and proof requirement ([issue #14](https://github.com/Cyfrin/audit-2026-10-vifi/issues/14))

Failing rule: [VF-UT-03](./specs/ViFiFactory/ViFiFactory_create_currency_ngn_point.spec#L9-L16). Known issue, [issue #14](https://github.com/Cyfrin/audit-2026-10-vifi/issues/14).

[`ViFiFactory::createCurrency`](https://github.com/ViFiLabs/protocol/blob/47de00c20c0dd0d2edfaeb6c97486f93c03e00c9/src/ViFiFactory.sol#L181-L184) checks only that the rate source has code and answers plausibly: a nonzero `rate(id)`, `false` from `isStale(id)` and `true` from `isBound(id)`. It stores the address, the core never compares it with the chain's `OracleGate`, and no setter replaces it, so any contract that answers those three calls prices the currency for its whole life, outside the gate's band, move budget and proof requirement. In the counterexample, at the NGN deployment's admission (the config's genesis, fees, floor, amplification and spacing, sent by the core's keeper), createCurrency completes with its rate source at 0x2711 while the scene's `OracleGate` sits at 0x6a8d. Not established by this rule: the mints and reverse fills a chosen rate then prices.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// VF-UT-03: a completed createCurrency at the NGN point took the OracleGate as its rate source.
rule utVfACompletedCreationAtTheNgnPointTookTheOracleGate(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);

    createCurrency(e, p);

    assert(p.rateSource == _Gate, "the registered currency prices from the chain's gate");
}
```

<img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Not decided after the fixes.

<a id="issue-audit-15"></a>

### `MetaVifi::_chargeAllocatorDefendBudget` counts the hub the Allocator fills with `MetaVifi::pushToHub`, so a push raises what the Allocator may still spend in its defend window ([issue #15](https://github.com/Cyfrin/audit-2026-10-vifi/issues/15))

Failing rule: [MV-VT-30](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_hub_push_defend.spec#L14-L23). Known issue, [issue #15](https://github.com/Cyfrin/audit-2026-10-vifi/issues/15).

The per-window cap is `MetaVifi::i_defendCapBps` (at most 25%) of the currency's escrow, which `MetaVifi::_chargeAllocatorDefendBudget` reads at spend time as `sU + qU + bU + hU`. The hub term `hU` is filled by the Allocator's own `MetaVifi::pushToHub`, which moves up to `MetaVifi::deployableFloat` into any one currency's hub and carries no defend budget. Within one window the Allocator can push, call `MetaVifi::deployHubToHeadroom` for up to the new cap, and call `MetaVifi::pullFromHub` for the unspent remainder, with no `MetaVifi::defendSpentOf` charge. Not established by this rule: the spend and the pull that close the round trip.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-VT-30: a hub push never raises the Allocator's remaining defend allowance in its window.
rule vtMvAHubPushNeverRaisesTheAllocatorsDefendAllowance(env e, bytes32 id, uint256 amount) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    mathint before = mvDefendAllowance(e);

    _MetaVifi.pushToHub(e, id, amount);

    assert(mvDefendAllowance(e) <= before, "a push leaves the Allocator no more to defend with in its window");
}
```

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Shown by [`MV-VT-30a`](./specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_hub_push_defend_admitted_no_redemption_supply_run.spec#L18-L30). Issue #15 is acknowledged and the code is kept: a hub push still raises the Allocator's defend allowance.

<a id="issue-audit-16"></a>

### `VifiUSDC::setFees` accrues fees and sets the performance baseline on an unmarked NAV, so yield earned while the fee was off is billed once it is marked ([issue #16](https://github.com/Cyfrin/audit-2026-10-vifi/issues/16))

Failing rules: [VU-HL-38](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level_fee_change_mark.spec#L24-L36), [VU-HL-39](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level_fee_change_mark.spec#L38-L52), [VU-UT-30](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_perf_fee_switch_mark.spec#L18-L31). Known issue, [issue #16](https://github.com/Cyfrin/audit-2026-10-vifi/issues/16).

`VifiUSDC::setFees` calls `_accrueTimeFees()` and, when the performance fee goes from zero to nonzero, takes `sharePrice()` as the `VifiUSDCStorage::highWaterMark` baseline without first calling `_markBeforePricing()`, which every other pricing path does. `MetaVifi::nav()` counts a venue gain only after `MetaVifi::markYield` books it, so the baseline excludes yield since the last mark. The next deposit or `VifiUSDC::fulfillEpoch` marks that yield, the price passes `highWaterMark`, and `VifiUSDC::_accrueTimeFees` bills `perfFeeBps` of it, although it was earned while the fee was zero. Not established by these rules: the fee the next mark bills.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// VU-HL-38: a fee change bills the elapsed management fee only after the keeper marks the yield.
rule hlVuAFeeChangeBillsTheManagementFeeOnlyAfterAMark(env e, uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) {
    setupVifiUSDCValidState(e);
    require(ghostVuCcMarksSeen == 0, "SAFE: the rule's own count of the keeper's marks, started at zero");
    mathint clockBefore = ghostVuLastFeeAccrual64;
    bool billsTime = ghostVuMgmtFeeBps16 != 0 && to_mathint(e.block.timestamp) != clockBefore
        && ghostERC20TotalSupply256[_VifiUSDC] > 0;

    setFees(e, entry, exit, mgmt, perf);

    assert(billsTime => ghostVuCcMarksSeen > 0 && ghostVuCcFeeClockAtFirstMark == clockBefore,
        "the management time is priced on a freshly marked NAV");
}

// VU-HL-39: once time has passed, a fee change bills the old performance rate only after the keeper's mark.
rule hlVuAFeeChangeBillsTheOldPerformanceRateOnlyAfterAMark(env e, uint16 entry, uint16 exit, uint16 mgmt,
    uint16 perf)
{
    setupVifiUSDCValidState(e);
    require(ghostVuCcMarksSeen == 0, "SAFE: the rule's own count of the keeper's marks, started at zero");
    mathint clockBefore = ghostVuLastFeeAccrual64;
    bool billsGain = ghostVuPerfFeeBps16 != 0 && to_mathint(e.block.timestamp) != clockBefore
        && ghostERC20TotalSupply256[_VifiUSDC] > 0;

    setFees(e, entry, exit, mgmt, perf);

    assert(billsGain => ghostVuCcMarksSeen > 0 && ghostVuCcFeeClockAtFirstMark == clockBefore,
        "the gain over the high water mark is priced on a freshly marked share price");
}

// VU-UT-30: switching the performance fee on with shares outstanding marks the yield first, so the fee starts after it.
rule utVuSwitchingThePerformanceFeeOnMarksFirst(env e, uint16 entryBps, uint16 exitBps, uint16 mgmtBps,
    uint16 perfBps)
{
    setupVifiUSDCValidState(e);

    bool switchOn = ghostVuPerfFeeBps16 == 0 && perfBps != 0 && ghostERC20TotalSupply256[_VifiUSDC] > 0;
    mathint marksBefore = ghostVifiKeeperMarkCalls;

    setFees(e, entryBps, exitBps, mgmtBps, perfBps);

    assert(switchOn => ghostVifiKeeperMarkCalls > marksBefore,
        "switching the performance fee on marks the yield first");
}
```

<a id="fixed-issue-audit-16"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed on the reported path.

<a id="issue-audit-17"></a>

### `WaterfallLib::markYield` books AYC gain only to live currencies, so yield on float deployed while no currency is live stays out of `MetaVifi::nav` until a currency is admitted and vifiUSDC is priced without it ([issue #17](https://github.com/Cyfrin/audit-2026-10-vifi/issues/17))

Failing rule: [MV-UT-127](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_gain_no_live.spec#L9-L28). Known issue, [issue #17](https://github.com/Cyfrin/audit-2026-10-vifi/issues/17).

`MetaVifi::deployIdle` lets the Allocator place the float `MetaVifi::aU` in an AYC venue whether or not any currency exists. Venue gain reaches the price only through `WaterfallLib::markYield`, which credits live currencies' headroom in proportion to escrow, and with no live currency `WaterfallLib::_markGain` returns early. While no currency is live, every deposit and every `VifiUSDC::fulfillEpoch` price excludes the venue gain earned on the float. Not established by this rule: the jump in NAV at the first mark after an admission, which the issue describes.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-UT-127: with no live currency, a mark books a gain its one venue reads and the backing covers.
rule utMvAMarkWithNoLiveCurrencyBooksAGainItReads(env e, uint256 aU, uint256 tU) {
    require(mvWaterfallIdsDistinct(), "TRUSTED: the factory registers an id once (CurrencyExists)");
    uint256 m = _WaterfallMark.venueCount();
    address v0 = _WaterfallMark.venueAt(0);
    mathint w0 = _WaterfallMark.watermarkOf(v0);
    mathint idle = ghostWfTokenBalance[_WaterfallMark.usdcToken(e)][_WaterfallMark];
    mathint escrows = mvWaterfallBookedEscrows();
    bool noLive = mvWaterfallNoLiveCurrency();
    bool trusted = wfGainReadTrusted(e, v0);
    mathint read = wfGainReadValue(v0, w0);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    bool backedGain = trusted && read > w0 && idle + read > aU + tU + escrows;
    assert(m == 1 && noLive && backedGain => newAU > aU || y > 0, "the float or an escrow takes part of what was read");
}
```

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Issue #17 is acknowledged: with no live currency a mark still books no venue gain, which stays out of the NAV until a currency is admitted.

<a id="issue-audit-18"></a>

### `OracleGate::setMoveBudgetBps` below the window's spent total makes `OracleGate::poke` reject even an unchanged-rate print, so a live feed cannot refresh freshness and the currency can turn stale ([issue #18](https://github.com/Cyfrin/audit-2026-10-vifi/issues/18))

Failing rule: [OG-HL-27](./specs/oracle/OracleGate/OracleGate_properties_budget_retune.spec#L14-L28). Known issue, [issue #18](https://github.com/Cyfrin/audit-2026-10-vifi/issues/18).

`OracleGate::poke` rejects a print when `currentAccum + moveBps > state.guard.moveBudgetBps`, so normally an unchanged print (`moveBps = 0`) passes. `OracleGate::setMoveBudgetBps` and `OracleGate::setGuard` store a new budget in an open window without clamping or clearing `moveAccumBps`. After a budget is tightened below the spent total, every later print in that window, an unchanged one included, returns `MOVE_BUDGET`. Not established by this rule: that the currency turns stale.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// OG-HL-27: after a move budget retune, poke never turns down a print at the accepted rate for the budget.
rule hlOgAMoveBudgetRetuneNeverBlocksAnUnchangedPrint(env e, uint64 value) {
    setupOracleGateValidState(e);

    _OracleGate.setMoveBudgetBps(e, ghostOgCurrencyId, value);

    mathint printRate = ogPrintRate();
    mathint acceptedRate = ghostOgAcceptedRate128;

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    assert(printRate == acceptedRate => reason != DataTypes.RejectReason.MOVE_BUDGET,
        "an unchanged print is never refused for the budget");
}
```

<a id="fixed-issue-audit-18"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed, within a limit: shown by the claim restated at the live rate. Confirmed by [`OG-HL-27a`](./specs/oracle/OracleGate/OracleGate_properties_budget_live_rate.spec#L14-L29).

<a id="issue-audit-19"></a>

### `OracleGateStorage::_validateGuard` lets the move budget sit below the band, so an in-band print is refused for the budget in every window and the rate stays pinned ([issue #19](https://github.com/Cyfrin/audit-2026-10-vifi/issues/19))

Failing rule: [OG-HL-28](./specs/oracle/OracleGate/OracleGate_properties_fresh_window_budget.spec#L14-L29). Known issue, [issue #19](https://github.com/Cyfrin/audit-2026-10-vifi/issues/19).

`OracleGateStorage::_validateGuard` checks `bandBps` in [50, 2500] and `moveBudgetBps` in [500, 5000] separately and never requires the band to fit inside the budget. `OracleGate::poke` admits a print whose move is at most `bandBps`, then charges that whole move against the budget, even in a fresh window, and a rejection leaves the accepted rate unchanged, so each later print costs the same move again. `OracleGate::poke` can refuse a real in-band move in every window, pinning the accepted rate at its pre-move value until the Curator raises the budget. Not established by this rule: that `OracleGate::isStale` turns true once `tauStale` passes, and what then follows for `CoreLib::lambda` and the OTC fills.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// OG-HL-28: in a fresh window poke never refuses an in-band print for the move budget.
rule hlOgAnInBandPrintInAFreshWindowIsNeverRefusedForTheBudget(env e) {
    setupOracleGateValidState(e);
    require(to_mathint(e.block.timestamp) >= ghostOgWindowEnd64, "SCOPE: a fresh window, nothing spent in it yet");

    mathint printRate = ogPrintRate();
    mathint acceptedRate = ghostOgAcceptedRate128;
    mathint deviation = printRate > acceptedRate ? printRate - acceptedRate : acceptedRate - printRate;
    bool inBand = deviation * 10000 <= acceptedRate * ghostOgGuardBandBps64;

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    assert(inBand => reason != DataTypes.RejectReason.MOVE_BUDGET,
        "a print inside the band is not turned down for budget in a new window");
}
```

<a id="fixed-issue-audit-19"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed. Class rule: [`OG-VS-24`](./specs/oracle/OracleGate/OracleGate_valid_state_band_within_budget.spec#L12-L15). Confirmed by [`OG-HL-28a`](./specs/oracle/OracleGate/OracleGate_properties_fresh_window_budget_under_the_law.spec#L14-L32).

<a id="issue-audit-21"></a>

### `VifiUSDC` floors the entry and exit fees, so each deposit, mint and epoch strike books up to one raw USDC unit less than the configured rate to the manager purse ([issue #21](https://github.com/Cyfrin/audit-2026-10-vifi/issues/21))

Failing rules: [VU-UT-29](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_entry_fee_floor.spec#L28-L42), [VU-UT-36](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_fee_floor_faces.spec#L28-L42), [VU-UT-37](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_fee_floor_faces.spec#L44-L57). Known issue, [issue #21](https://github.com/Cyfrin/audit-2026-10-vifi/issues/21).

`VifiUSDC::deposit, mint` compute the entry fee, and `VifiUSDC::fulfillEpoch` the exit fee, as `Math.mulDiv(x, feeBps, BPS)` at its default floor rounding. The project's rule is "where a conversion rounds, round favor-the-protocol (the residue stays protocol-side)", and the core rounds its own swap fee up. The manager purse `MetaVifi::tU` collects up to one raw USDC unit (0.000001 USDC) less than the configured fee on each deposit, mint and epoch strike, and nothing on one whose gross is below 400 raw units at the launch rate of 25 bps. Not established by these rules: the size of the shortfall per call and at the launch rate.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// VU-UT-29: with no time fee a deposit's entry fee is at least its bps of the deposit, none left with the payer.
rule utVuADepositChargesAtLeastItsEntryFeeRate(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    mathint pendingBefore = ghostVuPendingFees256;
    mathint treasuryBefore = ghostMvCvlTU256;
    mathint entryBps = ghostVuEntryFeeBps16;
    bool noTimeFees = ghostVuMgmtFeeBps16 == 0 && ghostVuPerfFeeBps16 == 0;

    deposit(e, assets, receiver);

    mathint fee = (ghostVuPendingFees256 - pendingBefore) + (ghostMvCvlTU256 - treasuryBefore);
    assert(noTimeFees => fee * BPS_VU_CVL() >= assets * entryBps,
        "a deposit's fee is never below its bps of the deposit");
}

// VU-UT-36: with no time fee a mint's entry fee is at least its bps of its gross, none left with the payer.
rule utVuAMintChargesAtLeastItsEntryFeeRate(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);

    mathint pendingBefore = ghostVuPendingFees256;
    mathint treasuryBefore = ghostMvCvlTU256;
    mathint entryBps = ghostVuEntryFeeBps16;
    bool noTimeFees = ghostVuMgmtFeeBps16 == 0 && ghostVuPerfFeeBps16 == 0;

    uint256 assets = mint(e, shares, receiver);

    mathint fee = (ghostVuPendingFees256 - pendingBefore) + (ghostMvCvlTU256 - treasuryBefore);
    assert(noTimeFees => fee * BPS_VU_CVL() >= assets * entryBps,
        "a mint's fee is never below its bps of the mint's gross");
}

// VU-UT-37: an epoch strike's exit fee is at least its bps of the batch's gross obligations.
rule utVuAStrikeChargesAtLeastItsExitFeeRate(env e, uint64 ep) {
    setupVifiUSDCValidState(e);

    bool pricedBefore = ghostVuEpochFulfilled[ep];
    mathint exitBps = ghostVuExitFeeBps16;

    fulfillEpoch(e);

    mathint gross = ghostVuEpochSharesRequested256[ep] * ghostVuEpochPE256[ep] / SHARE_PRICE_TO_USDC_VU_CVL();
    mathint fee = gross - ghostVuEpochObligation256[ep];
    assert(!pricedBefore && ghostVuEpochFulfilled[ep] => fee * BPS_VU_CVL() >= gross * exitBps,
        "a strike's fee is never below its bps of the batch's gross");
}
```

<a id="fixed-issue-audit-21"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed on the reported path.

<a id="issue-audit-22"></a>

### `VifiUSDC::requestRedeem` accepts the vault itself as controller, so the owner's queued shares back a claim no caller can collect ([issue #22](https://github.com/Cyfrin/audit-2026-10-vifi/issues/22))

Failing rule: [VU-RV-47](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_vault_controller.spec#L19-L29). Known issue, [issue #22](https://github.com/Cyfrin/audit-2026-10-vifi/issues/22).

`VifiUSDC::requestRedeem` checks that the caller is the share owner or its operator but places no condition on `controller`. `VifiUSDC::_authorized` passes only when `msg.sender` is the controller or one of its operators, and the vault never calls its own `VifiUSDC::redeem, withdraw`. Shares queued with the vault's own address as controller are burned for USDC no caller can ever claim, so the owner loses their full redemption value. Not established by this rule: the burn at the strike and the epoch that never closes, which the issue describes.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// VU-RV-47: a redemption request naming the vault as its controller is refused, since no caller can claim it.
rule rvVuRequestRedeemRefusesTheVaultAsController(env e, uint256 shares, address controller, address owner) {
    setupVifiUSDCValidState(e);

    bool vaultController = controller == currentContract;

    requestRedeem@withrevert(e, shares, controller, owner);
    bool reverted = lastReverted;

    assert(vaultController => reverted, "a request only the vault could claim is never filed");
}
```

<a id="fixed-issue-audit-22"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed on the reported path.

<a id="issue-audit-23"></a>

### `AycLib::deployIdle` keeps a deposit that adds less value than it pays, so a venue whose shares an inflation has priced high takes the deposit for less ([issue #23](https://github.com/Cyfrin/audit-2026-10-vifi/issues/23))

Failing rule: [EA-UT-12](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_deposit.spec#L16-L26). Known issue, [issue #23](https://github.com/Cyfrin/audit-2026-10-vifi/issues/23).

`ERC4626Adapter::_deploy` deposits into the venue and ignores the shares it gets back, and `AycLib::deployIdle` books whatever the venue's value fails to rise by as friction, with no bound; nothing compares the value received with the USDC sent. On a low-supply venue anyone can inflate the share price before the core's first deposit, so the deposit rounds down to zero shares or to too few. On a vault without virtual shares the donor takes the whole deployment, 50,000 USDC in the test. Not established by this rule: the inflation of the venue by a donation before the core's first deposit, the donor's take of the deployment, the delisting a zero-share deployment blocks, and the core's acceptance of the shortfall.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// EA-UT-12: a deposit into an AYC venue raises the value of its shares by at least its USDC less one raw unit.
rule utAyADepositRaisesTheSharesValueByItsUsdcLessOneUnit(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);
    mathint grossBefore = grossValueOfTheAdaptersShares();

    _ERC4626Adapter.deposit(e, usdcIn);
    mathint grossAfter = grossValueOfTheAdaptersShares();

    assert(grossAfter >= grossBefore + usdcIn - 1,
        "the adapter's shares gain all the USDC it puts in, bar one raw unit");
}
```

<a id="fixed-issue-audit-23"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed, within a limit: within the fix's two-raw-unit deposit bound (shown by [`EA-RC-07a`](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_deposit_two_units.spec#L30-L40)). Confirmed by [`EA-UT-12a`](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_deposit_two_units.spec#L16-L26).

<a id="issue-audit-24"></a>

### `BaseAYCAdapter::withdrawExact` books as consumed the whole value of the vault shares a pull burns, so an exact pull from a vault of high-priced shares consumes more than it pays ([issue #24](https://github.com/Cyfrin/audit-2026-10-vifi/issues/24))

Failing rules: [VU-HL-54](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_claim_friction.spec#L48-L65), [EA-UT-10](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_accounting.spec#L14-L21). Known issue, [issue #24](https://github.com/Cyfrin/audit-2026-10-vifi/issues/24).

`BaseAYCAdapter::withdrawExact` measures the venue value a withdrawal consumed and returns it without comparing it with the amount paid out. `AycLib::fund` adds `consumed - pull` to the friction, and `MetaVifi::_bookFriction` takes it from the float with no limit other than the free float. On a venue inflated by a donation each share unit is worth many raw USDC units, so an exact withdrawal burns a whole share unit and the value left behind accrues to the venue's other holders. Not established by these rules: the inflation of the venue before the core deposits, and the donor's profit from repeated payouts.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// VU-HL-54: a withdrawal or a redemption never lowers the holders' share price by more than one unit.
rule hlVuAClaimNeverLowersTheStayersSharePriceByMoreThanOneUnit(env e, method f, uint256 amount, address receiver,
    address controller)
filtered { f -> f.selector == sig:redeem(uint256, address, address).selector
    || f.selector == sig:withdraw(uint256, address, address).selector } {
    setupVifiUSDCValidState(e);

    bool inScope = ghostERC20TotalSupply256[_VifiUSDC] != 0 && ghostVuMgmtFeeBps16 == 0 && ghostVuPerfFeeBps16 == 0;
    mathint before = sharePrice(e);

    if (f.selector == sig:redeem(uint256, address, address).selector) {
        redeem(e, amount, receiver, controller);
    } else {
        withdraw(e, amount, receiver, controller);
    }

    assert(inScope => sharePrice(e) + 1 >= before, "no claim lowers the price of the holders who stay");
}

// EA-UT-10: an exact withdrawal from an AYC venue consumes at most the USDC it pays plus one raw unit.
rule utAyAnExactWithdrawalConsumesAtMostItsUsdcPlusOneUnit(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);

    uint256 consumed = _ERC4626Adapter.withdrawExact(e, usdcOut, to);

    assert(to_mathint(consumed) <= usdcOut + 1, "the shares a pull burns are worth at most one unit above its USDC");
}
```

<a id="fixed-issue-audit-24"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed, within a limit: under the core model's assumed pull count; within the fix's two-raw-unit bound per pull (shown by [`SA-RC-14`](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_friction_two_units.spec#L24-L31), [`SA-UT-14`](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_friction_uncapped.spec#L17-L29) and [`SA-RC-15`](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_friction_uncapped.spec#L33-L46)). Confirmed by [`SA-UT-12`](./specs/ayc/SusdsAdapter/SusdsAdapter_properties_friction_two_units.spec#L15-L22), [`VU-HL-53`](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_claim_friction.spec#L17-L46), [`VU-HL-54a`](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_claim_friction.spec#L67-L86) and [`EA-UT-10a`](./specs/ayc/ERC4626Adapter/ERC4626Adapter_properties_accounting_two_units.spec#L16-L23).

<a id="issue-audit-25"></a>

### `OracleZk::publishRate` activates a fresh print at once, so a print accepted in a block is the rate served in that block ([issue #25](https://github.com/Cyfrin/audit-2026-10-vifi/issues/25))

Failing rule: [GZ-HL-03](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_same_block.spec#L6-L16). Known issue, [issue #25](https://github.com/Cyfrin/audit-2026-10-vifi/issues/25).

`OracleZk::publishRate` is permissionless; it checks that the signed claim is genuine, not in the future and strictly newer than the last stored print, then calls `OracleGate::poke`, which accepts the print at once if it is within `tauO`, inside the band and inside the move budget. `OracleGate::rate` serves the new print immediately, and `MetaVifi::expansion` and `MetaVifi::contraction` read it in the same transaction. A caller holding two genuine readings can therefore publish the older one, trade at it and publish the newer one in the same transaction, after which the older reading reverts with `OracleZk__ProofNotNewer`. Not established by this rule: the trade that profits from it.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// GZ-HL-03: a print the gate accepts is not the rate it serves in the same block.
rule hlGzAnAcceptedPrintIsNotServedInItsOwnBlock(env e, bytes proof) {
    setupOracleGateLinkedOracleZkValidState(e);

    uint256 rateBefore = _OracleGate.rate(e, ghostOgCurrencyId);

    _OracleZk.publishRate(e, ghostOzCurrencyId, proof);

    uint256 rateAfter = _OracleGate.rate(e, ghostOgCurrencyId);
    assert(rateAfter == rateBefore, "the rate served in a block is the one accepted before it");
}
```

<a id="fixed-issue-audit-25"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed, within a limit: for what its rule states; from the linked gate's valid states, not all yet proved on the fixed code.

<a id="issue-audit-26"></a>

### `OracleZk::publishRate` orders proofs against the last stored print, including one the gate rejected, so a proof newer than the accepted print can revert as not newer ([issue #26](https://github.com/Cyfrin/audit-2026-10-vifi/issues/26))

Failing rule: [GZ-HL-02](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_ordering_floor.spec#L43-L64). Known issue, [issue #26](https://github.com/Cyfrin/audit-2026-10-vifi/issues/26).

`OracleZk::publishRate` requires each proof to be newer than the stored print and stores it before `OracleGate::poke` judges it, and a gate rejection does not revert, so a rejected print becomes the ordering floor. Publishing a newer out-of-band proof first freezes the accepted rate during a two-step move: the intermediate proof then reverts with `OracleZk__ProofNotNewer`, and unlike a move-budget rejection this does not clear when the window rolls. The caller needs only a genuine proof of the newer reading and no capital, and cannot choose the accepted rate. Not established by this rule: that the stored print was one the gate rejected, and the accepted rate held through a two-step move.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// GZ-HL-02: publishRate never refuses as not newer a proof newer than the gate's accepted print.
rule hlGzAProofNewerThanTheAcceptedPrintIsNotRefusedAsNotNewer(env e, bytes proof) {
    setupOracleGateLinkedOracleZkValidState(e);
    requireInvariant boundRequestOnlyForRegisteredCurrency(e);
    require(to_mathint(proof.length) < 2^24, "SAFE: no pool accepts a transaction over 128 KiB of calldata");
    require(ghostOzProofRequestVerifier == _ReclaimVerifierStub, "SCOPE: the bound verifier is the scene's stub");
    uint32 timestampS = _OracleZkProofDecoder.decodeTimestamp(e, proof);
    require(timestampS != 0 && to_mathint(timestampS) <= to_mathint(e.block.timestamp),
        "SCOPE: a signed time the publication's own check admits");
    require(!_ReclaimVerifierStub.refuses(_OracleZkProofIdentifierReader.decodeIdentifier(e, proof), timestampS),
        "SCOPE: a claim the bound verifier accepts");
    mathint acceptedBefore = ghostOgAcceptedPublishedAt64;
    mathint parsesBefore = ghostOzParserParseRateCount;
    mathint refusalsBefore = ghostOzParserRefusals;

    _OracleZk.publishRate@withrevert(e, ghostOzCurrencyId, proof);
    bool reverted = lastReverted;

    bool parsed = ghostOzParserParseRateCount == parsesBefore + 1 && ghostOzParserRefusals == refusalsBefore;
    assert(parsed && to_mathint(timestampS) > acceptedBefore => !reverted,
        "a parsed proof newer than the accepted print is published");
}
```

<a id="fixed-issue-audit-26"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed, within a limit: for proofs of one signature, parser and verifier modelled, shown by restated rules; from the linked gate's valid states, not all yet proved on the fixed code. Confirmed by [`GZ-HL-02a`](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_gate_floor.spec#L43-L66), [`GZ-RC-09`](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_gate_floor_facts.spec#L70-L93) and [`GZ-RC-06d`](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_gate_floor_facts.spec#L43-L68).

<a id="issue-audit-27"></a>

### `OracleGate::bindProofRequest` replaces a currency's proof request but keeps the print proven under the retired one, so `OracleGate::poke` can still accept the retired source's rate ([issue #27](https://github.com/Cyfrin/audit-2026-10-vifi/issues/27))

Failing rule: [GZ-HL-04](./specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_rebind.spec#L6-L18). Known issue, [issue #27](https://github.com/Cyfrin/audit-2026-10-vifi/issues/27).

`OracleGate::bindProofRequest` calls `OracleZk::registerProofRequest`, which overwrites the request and leaves `OracleZk::s_prints` as it is. `OracleGate::poke` is permissionless and judges whatever `OracleZk::latestPrint` returns, with no record of which request proved it; a print that `poke` rejected on the move budget stays stored, and once the move window rolls, the next `poke` accepts it if it was signed within `tauO`. After the Curator retires a rate source, a print that source signed can still become the accepted rate, up to `bandBps` away from the last accepted rate. Not established by this rule: the issue's case, a retired print first refused on the move budget and accepted once the window rolls.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// GZ-HL-04: after a rebind to another parameters hash, poke never accepts the print proven under the old one.
rule hlGzARebindRetiresThePrintOfTheOldRequest(env e1, env e2, DataTypes.RateProofRequestParams request) {
    setupOracleGateLinkedOracleZkValidState(e1);
    require(e2.block.timestamp >= e1.block.timestamp, "SAFE: the poke comes at or after the rebind");
    bool otherRequest = request.parametersHash != ghostOzProofRequestParametersHash;

    _OracleGate.bindProofRequest(e1, ghostOgCurrencyId, request);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e2, ghostOgCurrencyId);

    assert(otherRequest => !accepted, "no print proven under a retired request becomes the accepted rate");
}
```

<a id="fixed-issue-audit-27"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed, within a limit: from the linked gate's valid states, not all yet proved on the fixed code.

<a id="issue-audit-29"></a>

### `MetaVifi::_runTermination` locks the termination rate at the vpAMM's spot price, so a trade just before a permissionless termination moves the rate it locks ([issue #29](https://github.com/Cyfrin/audit-2026-10-vifi/issues/29))

Failing rule: [MV-UT-156](./specs/MetaVifi/MetaVifi_math/MetaVifi_unit_tests_rho_sale.spec#L21-L29). Known issue, [issue #29](https://github.com/Cyfrin/audit-2026-10-vifi/issues/29).

When a currency terminates, `MetaVifi::_runTermination` fixes the termination rate `lockedD` as `pR` plus `rho`, the vpAMM's live spot price, read with no averaging, snapshot or bound, and every FT then redeems through `MetaVifi::claimFiat` at `1 ÷ lockedD` dollars, so a lower `lockedD` moves dollars from the vault's termination take to FT holders, one for one. Anyone can trigger termination once it is due, and anyone can push the spot price down with an ordinary USDC → FT swap. An attacker therefore swaps, triggers termination and redeems all its FT in one transaction, taking part of the vault's share for itself and for the other FT holders. Not established by this rule: `pR`'s own move in that trade, the vault's take, the one-transaction sequence of expansion, `VifiKeeper::enforceTermination` and `MetaVifi::claimFiat`, and the attacker's profit.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-UT-156: a pool price an RT sale moves to never lowers the rho a termination's lock reads.
rule utMvAPoolPriceAnRtSaleMovesToNeverLowersTheLocksRho(uint160 before, uint160 after) {
    requireAnRtSalesTwoPrices(before, after);

    mathint rhoBefore = rhoAt(before);
    mathint rhoAfter = rhoAt(after);

    assert(rhoAfter >= rhoBefore, "the rho the lock reads does not fall with the sale's price");
}
```

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Issue #29 is acknowledged and the code is kept: a trade before a termination still moves the rate the termination locks.

<a id="issue-audit-30"></a>

### `CoreLib::rho` over-reads the `vpAMM` price, so `AirlockLib::liquidCapacity` can promise more than `AirlockLib::removeDepth` delivers and `MetaVifi::_raise` reverts on a loss larger than all live depth ([issue #30](https://github.com/Cyfrin/audit-2026-10-vifi/issues/30))

Failing rule: [MV-UT-140](./specs/MetaVifi/MetaVifi_math/MetaVifi_unit_tests_rho_point.spec#L9-L16). Known issue, [issue #30](https://github.com/Cyfrin/audit-2026-10-vifi/issues/30).

`CoreLib::rho` (src/lib/CoreLib.sol:142-147) reads the vpAMM price as `raw`, amount1 per amount0 in WAD, floored, and returns `1e36 / raw` when FT is currency0. The floor before the inversion makes rho read above the pool's own price of FT per RT, the same root as [issue #20](https://github.com/Cyfrin/audit-2026-10-vifi/issues/20), its closed draft. `AirlockLib::liquidCapacity` divides the parked-fiat budget by the gap between the protocol rate and that rho (src/lib/AirlockLib.sol:268-271), so it can count more than `removeDepth` then exercises. In the counterexample, at one pool price with FT as currency0, rho reads 710511 raw units above the largest value the pool's price allows. Not established by this rule: the `ParkedFiatShortfall` revert that a raise asking for the whole capacity then meets in `VifiKeeper::markYield`, which the issue describes.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-UT-140: rho never reads above the pool's own price of FT per RT, at one pool price with FT as currency0.
rule utMvRhoNeverReadsAboveThePoolsPriceAtOnePoint() {
    uint160 sqrtPrice = require_uint160(RHO_POINT_SQRT_PRICE_MV_CVL());

    mathint rho = rhoAt(sqrtPrice);

    assert(rho * sqrtPrice * sqrtPrice <= 10^18 * 2^192, "rho never reads above the pool's own price");
}
```

<img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Not decided after the fixes.

<a id="issue-audit-31"></a>

### `MetaVifi::convertExcessHeadroom` sizes the excess from the live redemption supply, so a contraction raises what a conversion can move by rrMax - 1 on each dollar it burns ([issue #31](https://github.com/Cyfrin/audit-2026-10-vifi/issues/31))

Failing rules: [MV-VT-29](./specs/MetaVifi/MetaVifi_swaps/MetaVifi_exit_out_slice_excess.spec#L33-L51), [MV-HL-71a](./specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_round_trip_full_point_two_doors.spec#L5-L21). Known issue, [issue #31](https://github.com/Cyfrin/audit-2026-10-vifi/issues/31).

`AirlockLib::convertExcessHeadroom` keeps `rrMax` times the redemption supply read at call time and moves the rest of the escrow `sU` to the hub `hU`. Ignoring rounding, a contraction that burns redemption tokens worth `d` USDC lowers both the redemption supply and `sU` by `d`, so with `rrMax` above one the cap falls faster than the escrow and `(rrMax - 1) * d` becomes convertible. The caller converts it, then expands the same USDC back, and the expansion restores the supply but leaves the hub balance where it is. Not established by these rules: the conversion that moves the added excess into the hub, the expansion that closes the round trip, and the subsidy later expanders lose.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-VT-29: a contraction never raises a currency's convertible excess beyond the exit's rounding.
// NOTE: Both contraction modes and the desk run here as code; rrMax is any cap the core's constructor admits.
rule vtMvAContractionNeverRaisesTheConvertibleExcess(env e, bytes32 id, int256 amount, bytes data, uint256 rrMax) {
    requireVarqExitKeyMatchesTokens(id);
    requireVarqExitPoolManagerApart();
    requireVarqExitLegsOverThisCore(id);
    address ft = _VarqExit.ftOf(id);
    address rt = _VarqExit.rtOf(id);
    require(ft != rt, "TRUSTED: ViFiFactory makes both legs fresh and apart");
    require(rrMax >= 10^18, "SAFE: the core's constructor refuses a reserve-ratio cap below one (RrMaxBelowPar)");
    mathint before = convertibleExcess(id, rrMax);
    mathint redemptionBefore = ghostERC20TotalSupply256[rt] / 10^12;
    mathint escrowBefore = _VarqExit.sUOf(id);

    _VarqExit.contraction(e, id, amount, data);

    assert(convertibleExcess(id, rrMax) <= before + exitRoundingSlack(id, redemptionBefore, escrowBefore),
        "the escrow a conversion could move grows in an exit by its rounding at most");
}

// MV-HL-71a: a conversion right after a contraction of one FT moves at most the prior excess.
// NOTE: At one point at loop bound 1: one FT exact in, then the conversion.
rule hlMvAConversionAfterAContractionMovesAtMostThePriorExcess(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    requireTheRoundTripsFullPoint(e, id, amount, recipient, data);
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint priorExcess = mvConvertibleExcess();

    _MetaVifi.contraction(e, id, amount, recipient, data);
    mvContractionAnswersAtTheFullPoint(e, recipient, 47578200681319834, 716000000000000,
        645843187052842777622979485864, 41966);
    _MetaVifi.convertExcessHeadroom(e, id);

    assert(ghostMvOneCurrencyHU256 <= hubBefore + priorExcess,
        "the hub gains at most the escrow the cap left free before the exit");
}
```

<img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Not decided after the fixes.

<a id="issue-audit-32"></a>

### `AycLib::lowerWatermarksForRaise` gives a realized loss to the first listed venues below their watermarks, so the listing order decides whose recovery is booked ([issue #32](https://github.com/Cyfrin/audit-2026-10-vifi/issues/32))

Failing rule: [MV-UT-155](./specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice_order_watermarks.spec#L8-L23). Known issue, [issue #32](https://github.com/Cyfrin/audit-2026-10-vifi/issues/32).

After a forced realization, [`AycLib::lowerWatermarksForRaise`](https://github.com/ViFiLabs/protocol/blob/47de00c20c0dd0d2edfaeb6c97486f93c03e00c9/src/lib/AycLib.sol#L232-L247) walks the registry in listing order and lowers each trusted venue below its watermark by the lesser of its own fall and what is left of the realized amount. A venue can sit below its watermark for a fall the realization did not come from, which `WaterfallLib::_markLoss` leaves while backing covers it; listed first, it takes the reduction, and the venue that lost the dollars keeps a watermark above its value, so its recovery books nothing. In the counterexample a realized 1 leaves the two watermarks at 5 and 3 in one listing order and not in the other. At a held size, two venues marked at 1,000,000 USDC and worth 900,000 each, after a realization of 150,000, end at 900,000 and 950,000 in one order and at 950,000 and 900,000 in the other.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-UT-155: a raise lowers the same watermarks whatever the listing order of two venues.
rule utMvARaiseLowersTheSameWatermarksWhateverTheListingOrder(env e, uint256 realized) {
    setupMvAycCapOrderSlice(e);
    require(mvAycCapOrderListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins, the orders compared");
    storage init = lastStorage;

    _AycOrder.lowerWatermarksForRaise(e, realized);
    mathint aInOrder = _AycOrder.markedOf(_AycVenueA);
    mathint bInOrder = _AycOrder.markedOf(_AycVenueB);

    _AycOrder.swapFirstTwoVenues(e) at init;
    _AycOrder.lowerWatermarksForRaise(e, realized);

    assert(_AycOrder.markedOf(_AycVenueA) == aInOrder && _AycOrder.markedOf(_AycVenueB) == bInOrder,
        "a raise leaves each venue one watermark under either listing order");
}
```

<a id="fixed-issue-audit-32"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed on the reported path. Confirmed by [`MV-UT-155d`](./specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice_order_watermarks_trusted.spec#L11-L47). At this revision the restated rule [`MV-UT-155d`](./specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice_order_watermarks_trusted.spec#L11-L47) passes; the original rule stays violated.

<a id="issue-audit-34"></a>

### `ThetaClockLib` makes a theta termination due at the instant theta dips back under its floor while a breach record is curing ([issue #34](https://github.com/Cyfrin/audit-2026-10-vifi/issues/34))

Failing rule: [MV-UT-24](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice.spec#L17-L34). Known issue, [issue #34](https://github.com/Cyfrin/audit-2026-10-vifi/issues/34).

When theta returns above the floor, the running stretch is added to a stored total, belowFor, which is only wiped once the recovery has held for a full grace window. `VifiKeeper::enforceTermination` asks that theta is under the floor at the moment of the read and that the time counted has reached the grace window, not that any of that time belongs to the stretch that is open now. For a currency that spent a full grace window under its floor, was not closed, and then recovered, a dip of zero duration is enough: in one transaction the caller borrows USDC, expands, and calls `VifiKeeper::enforceTermination`, which closes the currency. Not established by this rule: that a flash-loan expansion puts theta under the floor in one transaction, that a keeper then terminates the currency, and that the close pays the caller out of the vault.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-UT-24: while a breach record cures, a step into a stretch below after time above is never due at that step.
rule utMvAStepIntoAStretchBelowIsNeverDue(env e, uint256 t, uint256 cUntil, uint256 gUntil, uint256 grace) {
    require(grace > 0, "SAFE: the core's constructor keeps the grace window positive");
    setupThetaClockStepStart(grace);
    require(_ThetaClock.breachedAt() != 0 && !_ThetaClock.below() && t - _ThetaClock.since() < grace,
        "SCOPE: a curing record that this step does not clear");
    require(_ThetaClock.since() >= _ThetaClock.breachedAt()
        && _ThetaClock.belowFor() <= _ThetaClock.since() - _ThetaClock.breachedAt(),
        "SAFE: ThetaClockLib's step keeps since at or past breachedAt, and the time below within that span");
    require(_ThetaClock.clock.heldSince == 0,
        "SAFE: ThetaClockLib's step zeroes heldSince as a stretch below ends, so a recovery holds none");
    require(t > _ThetaClock.since(), "SCOPE: some time above the floor before the step");

    _ThetaClock.step(e, true, t, cUntil, gUntil, grace);
    bool dueAfter = _ThetaClock.due(t, cUntil, gUntil, grace);

    assert(!dueAfter, "no close falls due at the step that starts the dip");
}
```

<a id="fixed-issue-audit-34"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed, within a limit: for what the fixed clock's rules state; two never-due claims hold under their premises (shown by [`MV-RC-39`](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice.spec#L38-L54)). Confirmed by [`MV-VS-121`](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_fixed_dip.spec#L10-L17), [`MV-UT-24a`](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_fixed_dip.spec#L21-L37), [`MV-UT-11a`](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_fixed.spec#L11-L25), [`MV-UT-13a`](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_fixed.spec#L27-L40), [`MV-UT-109a`](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_fixed.spec#L42-L57), [`MV-UT-110a`](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_fixed.spec#L59-L79), [`MV-UT-111a`](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_fixed.spec#L81-L101), [`MV-UT-112a`](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_fixed.spec#L103-L118), [`MV-UT-24b`](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_saved_total.spec#L17-L32) and [`MV-UT-201`](./specs/MetaVifi/MetaVifi_termination_theta/MetaVifi_theta_clock_slice_saved_total.spec#L5-L15). On a re-read: the same claim, re-read from states holding three facts of the fixed clock (an open record keeps a stretch start; the clock keeps the times its breach time subtracts in order; the saved total stays within the grace window), on ThetaClockLibAnswersHarness, which adds two view getters.

<a id="issue-audit-36"></a>

### `AycLib::fund` asks a venue that reports no withdrawable amount for the shortfall capped only at its value, and never asks it again, so a payout reverts with VenueCannotPay while the venues together can pay it ([issue #36](https://github.com/Cyfrin/audit-2026-10-vifi/issues/36))

Failing rule: [MV-RV-155](./specs/MetaVifi/MetaVifi_venues_payable/MetaVifi_venue_slice_payable_fund.spec#L33-L44). Known issue, [issue #36](https://github.com/Cyfrin/audit-2026-10-vifi/issues/36).

`AycLib::fund` tops the core's idle USDC up to a payout by walking the listed venues once, in listing order, and lowers each pull to what the venue says it can pay only when that report is not zero. When the report is zero the venue is asked for the whole remaining shortfall in one call; if it can pay only part of that, the call reverts, the `catch` moves on, and the loop does not come back to it with a smaller amount. `ERC4626Adapter::withdrawableNow` returns the vault's `maxWithdraw`, and Morpho Vaults V2, the default venue, reports zero there, so an exit reverts while the liquidity to pay it is there. Not established by this rule: the audit's case, where a later venue pays all it is asked.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-RV-155: a payout never refuses while the idle USDC and the venues' payable amounts cover it.
rule rvMvAPayoutNeverRefusesWhileTheVenuesCanPayIt(env e, uint256 amount) {
    setupMvVenueSlicePayable(e);
    require(mvVenueSliceListsTheTwoCapacityVenues(), "SCOPE: the registry lists the two capacity venues");
    mathint cover = requireTwoPayableVenues();

    _WaterfallMark.fund@withrevert(e, amount);
    bool refused = lastReverted;

    assert(e.msg.value == 0 && cover >= to_mathint(amount) => !refused,
        "a payout the idle USDC and the venues can pay goes through");
}
```

<img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Not decided after the fixes.

<a id="issue-audit-37"></a>

### `AycLib::fund` sets a venue's watermark to zero when a pull exceeds it, so the venue's unbooked gain leaves as plain USDC and no mark books it ([issue #37](https://github.com/Cyfrin/audit-2026-10-vifi/issues/37))

Failing rule: [MV-UT-152](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_watermark.spec#L21-L38). Known issue, [issue #37](https://github.com/Cyfrin/audit-2026-10-vifi/issues/37).

[`AycLib::fund`](https://github.com/ViFiLabs/protocol/blob/47de00c20c0dd0d2edfaeb6c97486f93c03e00c9/src/lib/AycLib.sol#L204-L210) lowers a paying venue's watermark by what the pull consumed, down to zero. Between two marks a venue can hold gain above its watermark; a pull larger than the watermark takes part of that gain out as plain USDC, and `WaterfallLib::_markGain` books only a venue's value above its watermark, so no mark books what the pull took above it. In the counterexample an honest venue holding a gain pays a pull of 2 on a watermark of 1 and keeps its principal: the watermark falls by 1, not by the 2 consumed. At a held size, a venue marked at 1,000,000 USDC and worth 1,100,000 that pays a 1,050,000 USDC pull leaves 50,000 USDC of gain unbooked. Not established by this rule: a later loss that this unowned backing absorbs unbooked.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-UT-152: a payout never takes a venue's unbooked gain out unbooked: its watermark falls by all it consumed.
rule utMvAPayoutLowersAVenuesWatermarkByAllItConsumed(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    uint256 stateA = _AycVenueA.stateCount();
    requireVenueAHoldsAnUnbookedGain(stateA);
    mathint watermark = _WaterfallMark.watermarkOf(_AycVenueA);
    uint256 callsBefore = _AycVenueA.withdrawCalls();

    _WaterfallMark.fund(e, amount);

    requireVenueAPaysExactlyItsAsk(stateA);
    uint256 next = mvVenueNextState(stateA);
    bool emptied = !_AycVenueA.refusesPrincipalAt(next) && _AycVenueA.principalAt(next) == 0;
    assert(_AycVenueA.withdrawCalls() > callsBefore && !emptied
        => watermark - _WaterfallMark.watermarkOf(_AycVenueA) == to_mathint(_AycVenueA.lastAsked()),
        "a pull lowers the venue's watermark by its whole ask");
}
```

<a id="fixed-issue-audit-37"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed, within a limit: shown at a zero watermark; payment partly from a positive watermark proved, not shown. Confirmed by [`MV-UT-152a`](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_watermark_fixed.spec#L8-L36) and [`MV-RC-222`](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_watermark_fixed_open_reach.spec#L10-L38). At this revision the restated rule [`MV-UT-152a`](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_watermark_fixed.spec#L8-L36) passes; the original rule stays violated.

<a id="issue-audit-39"></a>

### `MetaVifi::maxDraw` withholds a loss beyond the protocol's loss-absorbing capacity from the redemption reservation, so fulfilled-epoch `vifiUSDC` redeemers cannot draw what was reserved for them ([issue #39](https://github.com/Cyfrin/audit-2026-10-vifi/issues/39))

Failing rules: [MV-HL-58](./specs/MetaVifi/MetaVifi_high_level_float/MetaVifi_high_level_reserved_float_draw.spec#L10-L21), [MV-HL-72](./specs/MetaVifi/MetaVifi_high_level_vault/MetaVifi_high_level_vault_liquidity_backing.spec#L14-L25), [MV-RV-153](./specs/MetaVifi/MetaVifi_reverts_redeemers_refused/MetaVifi_reverts_payouts_while_redeemers_refused.spec#L8-L22), [MV-RV-154](./specs/MetaVifi/MetaVifi_reverts_redeemers_refused/MetaVifi_reverts_payouts_while_redeemers_refused.spec#L24-L38), [MV-RV-156](./specs/MetaVifi/MetaVifi_reverts_redeemers_refused/MetaVifi_reverts_rent_while_redeemers_refused.spec#L8-L22). Known issue, [issue #39](https://github.com/Cyfrin/audit-2026-10-vifi/issues/39).

A loss larger than the protocol's loss-absorbing capacity stays as an unbooked loss, and `MetaVifi::maxDraw` returns the vault float `aU` minus the unbooked loss, which by this point comes entirely out of `aResU`, the float reserved for redeemers whose shares burned in a priced epoch. `VifiUSDC` refuses every redemption claim while the float cannot cover the reservations, which is the case as soon as any unbooked loss remains. FT holders (`MetaVifi::claimFiat`), Guarantors (`MetaVifi::claimRent`) and the manager (`MetaVifi::collectManagerFee`) are paid in full. Not established by these rules: the size of each payout against what its payee is owed.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-HL-58: with the libraries as written, a loss past the vault's claim leaves the reserved float drawable.
rule hlMvALossPastTheVaultClaimLeavesTheReservedFloatDrawable(env e) {
    setupMetaVifiValidState(e);

    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    uint256 drawCeiling = _MetaVifi.maxDraw(e);

    assert(residual > vaultClaim => drawCeiling >= ghostMvAResU256,
        "the draw ceiling still covers every reserved dollar");
}

// MV-HL-72: an unbooked loss never lowers the liquidity report's backing below the reservation the float holds.
rule hlMvAnUnbookedLossNeverLowersTheBackingBelowTheHeldReservation(env e) {
    SETUP_MV(e, e);
    requireInvariant reservationWithinFloat(e);
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    assert(to_mathint(backing) >= MV_RESERVATION_THE_FLOAT_HOLDS(),
        "the report backs every reserved dollar the float holds, whatever the unbooked loss");
}

// MV-RV-153: collectManagerFee refuses while the vault's liquidity report reads backing below its reservation.
rule rvMvCollectManagerFeeRefusesWhileTheVaultRefusesItsRedeemers(env e, address to, uint256 amount) {
    SETUP_MV(e, e);
    requireInvariant reservationWithinFloat(e);
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    _MetaVifi.collectManagerFee@withrevert(e, to, amount);
    bool reverted = lastReverted;

    assert(backing < reserved && amount > 0 => reverted,
        "no manager fee is paid while the vault refuses its redeemers");
}

// MV-RV-154: claimFiat refuses while the vault's liquidity report reads backing below its reservation.
rule rvMvClaimFiatRefusesWhileTheVaultRefusesItsRedeemers(env e, bytes32 id, uint256 fiatAmount) {
    SETUP_MV(e, e);
    requireInvariant reservationWithinFloat(e);
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    _MetaVifi.claimFiat@withrevert(e, id, fiatAmount);
    bool reverted = lastReverted;

    assert(backing < reserved && fiatAmount > 0 => reverted,
        "no fiat claim is paid while the vault refuses its redeemers");
}

// MV-RV-156: claimRent pays no rent while the vault's liquidity report reads backing below its reservation.
rule rvMvClaimRentPaysNothingWhileTheVaultRefusesItsRedeemers(env e, bytes32 id, address holder) {
    SETUP_MV(e, e);
    requireInvariant reservationWithinFloat(e);
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);

    uint256 usdcOut = _MetaVifi.claimRent@withrevert(e, id, holder);
    bool reverted = lastReverted;

    assert(backing < reserved && !reverted => usdcOut == 0,
        "no rent is paid while the vault refuses its redeemers");
}
```

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Shown by [`MV-HL-58`](./specs/MetaVifi/MetaVifi_high_level_float/MetaVifi_high_level_reserved_float_draw.spec#L10-L21). Fails while a loss past the vault's claim is unbooked: `MetaVifi::maxDraw` then reads below the float reserved for priced redeemers. Before the next mark this is the window that the acknowledged remainder of issue #39 names; a loss past the rent and every holder's claim stays unbooked after the mark too, which the team keeps by design.

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Shown by [`MV-HL-72`](./specs/MetaVifi/MetaVifi_high_level_vault/MetaVifi_high_level_vault_liquidity_backing.spec#L14-L25). Fails in the window that the acknowledged remainder of issue #39 names: between a venue loss and the next mark the liquidity report reads backing below the reservation, and priced redeemers wait until the mark books the loss. The team acknowledged that holders can exit ahead of them in that window.

<img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Passed after the fixes; the fix is not confirmed yet. Shown by [`MV-RV-153`](./specs/MetaVifi/MetaVifi_reverts_redeemers_refused/MetaVifi_reverts_payouts_while_redeemers_refused.spec#L8-L22).

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Shown by [`MV-RV-154`](./specs/MetaVifi/MetaVifi_reverts_redeemers_refused/MetaVifi_reverts_payouts_while_redeemers_refused.spec#L24-L38). A limit of the fix, not an acknowledged remainder: `MetaVifi::claimFiat` is refused only while a loss past the vault's books and the rent is unbooked, the only loss that cuts the claims; under a smaller unbooked loss it stays open while the vault refuses its redeemers. In the counterexample it pays nothing.

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Shown by [`MV-RV-156`](./specs/MetaVifi/MetaVifi_reverts_redeemers_refused/MetaVifi_reverts_rent_while_redeemers_refused.spec#L8-L22). A limit of the fix, not an acknowledged remainder: `MetaVifi::claimRent` is refused only while a loss past the vault's own books is unbooked; under a smaller unbooked loss, which those books absorb at the next mark, it still pays rent while the vault refuses its redeemers.

<a id="issue-audit-42"></a>

### `AycLib::readState` values a silent venue at its watermark instead of its last trusted read, so a stale venue counts at a value no read gave ([issue #42](https://github.com/Cyfrin/audit-2026-10-vifi/issues/42))

Failing rule: [MV-UT-153](./specs/MetaVifi/MetaVifi_venues_ayc/MetaVifi_ayc_cap_slice_silent_read.spec#L8-L25). Known issue, [issue #42](https://github.com/Cyfrin/audit-2026-10-vifi/issues/42).

`AycLib::readState` returns the watermark as the venue's value whenever the venue is silent, which means its valuation read reverts or its price is older than `maxAge`, and every backing figure then uses that value, including the one that prices vifiUSDC shares. The watermark is deliberately allowed to differ from the live value, so a silent venue counted at its watermark, not at its last trusted read, is wrong in one of two directions: backing is overstated, and a later real loss elsewhere is never booked, or a loss that real holdings already cover is booked against the vault float `aU`. The vault refuses to price while a venue is silent, but only for its `freezeWindow`; after that, deposits, mints and epoch fulfilment resume on the watermark value. Not established by this rule: the two directions of the error and the pricing that reopens on that NAV once the `freezeWindow` has passed.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-UT-153: a venue that goes silent counts at the value of its last trusted read.
rule utMvASilentVenueCountsAtItsLastTrustedRead(env e1, env e2) {
    setupMvAycCapSlice(e1);
    setupEnv(e2);
    require(e2.block.timestamp > e1.block.timestamp, "SCOPE: the second read comes later, with nothing booked between");

    uint256 trustedValue;
    DataTypes.VenueState first;
    uint256 firstTime;
    trustedValue, first, firstTime = _AycSlice.readStateOf(e1, _AycVenueA);
    uint256 laterValue;
    DataTypes.VenueState later;
    uint256 laterTime;
    laterValue, later, laterTime = _AycSlice.readStateOf(e2, _AycVenueA);

    assert(first == DataTypes.VenueState.Trusted && later == DataTypes.VenueState.Stale => laterValue == trustedValue,
        "a stale read returns the value the trusted read before it gave");
}
```

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Issue #42 is acknowledged and the code is kept: a silent venue still counts at its watermark, not at its last trusted read.

<a id="issue-audit-43"></a>

### `ViFiFactory::createCurrency` bounds and the Issuer signs `p.ssammA`, but the ssAMM curve runs on the hook's own amplification, which is never compared with it or bounded ([issue #43](https://github.com/Cyfrin/audit-2026-10-vifi/issues/43))

Failing rule: [VF-UT-04](./specs/ViFiFactory/ViFiFactory_create_currency_ngn_point.spec#L18-L25). Known issue, [issue #43](https://github.com/Cyfrin/audit-2026-10-vifi/issues/43).

[`ViFiFactory::createCurrency`](https://github.com/ViFiLabs/protocol/blob/47de00c20c0dd0d2edfaeb6c97486f93c03e00c9/src/ViFiFactory.sol#L165-L173) checks that `p.ssammA` lies in `(0, 1_000_000)` and reads the ssAMM hook's `commitmentLock`, but never the hook's `amplification`, the immutable the curve runs on, and `p.ssammA` is not read again. So a currency completes on a hook whose amplification is neither the one the Issuer signed nor bounded. In the counterexample, at the NGN deployment's admission with `p.ssammA` = 1000, createCurrency completes on a hook whose amplification reads 0; the function never reads it, so any hook gives the same. Not established by this rule: the slippage the curve then gives the Guarantors' reserves.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// VF-UT-04: a completed createCurrency at the NGN point took a hook whose amplification is the signed one.
rule utVfACompletedCreationAtTheNgnPointTookTheSignedAmplification(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);

    createCurrency(e, p);

    assert(ghostVfNgnAmplification[p.ssammHook] == p.ssammA, "the pool's curve runs on what the Issuer signed");
}
```

<img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Not decided after the fixes.

<a id="issue-audit-45"></a>

### `VifiUSDC::_previewNav` reads the watermark of the retired adapter slot, so `previewDeposit` counts the venue position twice ([issue #45](https://github.com/Cyfrin/audit-2026-10-vifi/issues/45))

Failing rule: [VU-UT-38](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_preview_nav.spec#L18-L27). Known issue, [issue #45](https://github.com/Cyfrin/audit-2026-10-vifi/issues/45).

`VifiUSDC::previewDeposit` and `VifiUSDC::previewMint` price against `VifiUSDC::_previewNav`, meant to return the vault's NAV plus the venue gain the next mark will book; of the two values it subtracts, `live` is the total value of every listed venue and `marked` is the watermark of `MetaVifi::adapter`, the single-venue slot from before venues became a list, which nothing writes. So `marked` is always zero and the function returns the NAV plus the whole venue position, which is already inside the NAV: the preview counts it twice. Only the previews are affected. Not established by this rule: the mint face, `previewMint`, which reads the same call.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// VU-UT-38: with the venue gain all marked, a deposit preview prices at the live NAV, as convertToShares does.
rule utVuAPreviewWithTheVenueGainMarkedPricesAtTheLiveNav(env e, address venue, uint256 assets) {
    setupVifiUSDCValidState(e);
    require(ghostVuEntryFeeBps16 == 0, "SCOPE: no entry fee, so both views take one net");
    require(venue != 0 && ghostMvCvlAycTotal256 == ghostMvCvlAycMarked256[venue],
        "SCOPE: one venue holds the AYC position, its gain all marked");

    assert(previewDeposit(e, assets) == convertToShares(e, assets),
        "a preview with no unmarked gain prices at the live NAV");
}
```

<a id="fixed-issue-audit-45"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed, within a limit: shown with one listed venue and no fee. Confirmed by [`VU-UT-38a`](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_preview_nav_fixed.spec#L27-L38).

<a id="issue-audit-46"></a>

### `BaseAYCAdapter::withdrawExact` reports as consumed only the fall in the capped valuation, so yield a vault recognizes inside the withdrawal is paid out but never booked ([issue #46](https://github.com/Cyfrin/audit-2026-10-vifi/issues/46))

Failing rule: [MV-UT-202](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_pull_gain.spec#L17-L41). Known issue, [issue #46](https://github.com/Cyfrin/audit-2026-10-vifi/issues/46).

`ERC4626Adapter::_withdraw` asks its vault for an exact USDC payout. A compliant vault may recognize accrued assets during that call, before burning the adapter's shares; `BaseAYCAdapter::withdrawExact` then reports `consumed` as the fall in its capped valuation, which can be less than the USDC paid. `AycLib::_settlePull` lowers the watermark by `consumed` and adds `MetaVifi::pendingGain` only when the amount paid exceeds the old watermark, so the gain that made `consumed` smaller is carried nowhere: a 10 USDC payout that recognizes 5 USDC leaves the watermark at 95 while booked claims fall by 10, and a later unchanged mark credits nothing. Not established by this rule: that an admitted vault recognizes yield inside `withdraw`, and how far later payouts repeat it.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-UT-202: a payout books every unit an open venue pays, as the fall of its watermark or as pending gain.
// NOTE: The venue pays what it is asked and reports consumed the fall of its own value, which may be less.
rule utMvAPayoutBooksAllAnOpenVenuePays(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    require(_WaterfallMark.exposureCapOf(e, _AycVenueA) != 0, "SCOPE: venue A open, its exposure cap above zero");
    uint256 stateA = _AycVenueA.stateCount();
    mathint valueBefore = _AycVenueA.valuationAt(stateA);
    mathint valueAfter = _AycVenueA.valuationAt(mvVenueNextState(stateA));
    mathint delivered = _AycVenueA.deliveredAt(stateA);
    mathint consumed = _AycVenueA.consumedAt(stateA);
    mathint watermark = _WaterfallMark.watermarkOf(_AycVenueA);
    mathint pending = _WaterfallMark.pendingGainOf(e);
    uint256 callsBefore = _AycVenueA.withdrawCalls();
    uint256 bCallsBefore = _AycVenueB.withdrawCalls();

    _WaterfallMark.fund(e, amount);

    mathint asked = _AycVenueA.lastAsked();
    bool onePullOfA = _AycVenueA.withdrawCalls() == callsBefore + 1 && _AycVenueB.withdrawCalls() == bCallsBefore;
    bool paysTheAsk = delivered == asked && consumed <= asked && consumed == valueBefore - valueAfter;
    assert(onePullOfA && paysTheAsk
        => watermark - _WaterfallMark.watermarkOf(_AycVenueA) + _WaterfallMark.pendingGainOf(e) - pending >= asked,
        "every unit an open venue pays is booked as its watermark's fall or as pending gain");
}
```

<a id="fixed-issue-audit-46"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed, within a limit: all booked but the code's 2-unit withdraw friction; a pull that takes the whole venue books none of the yield found in it. Confirmed by [`MV-UT-202a`](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_pull_gain.spec#L43-L71).

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Shown by [`MV-UT-202`](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_pull_gain.spec#L17-L41). A limit the fix states, not a remainder of the issue: when a venue pays up to two raw units more than the value a pull consumes, the difference is still treated as withdraw friction and not booked.

<a id="issue-audit-47"></a>

### `ExitMath::optimalR` multiplies its floored discriminant by a WAD before the square root, so at a high admitted rate the exit sizing overflows and exact-input exits and the depth readers revert ([issue #47](https://github.com/Cyfrin/audit-2026-10-vifi/issues/47))

Failing rule: [MV-UT-203](./specs/MetaVifi/MetaVifi_math_exit/MetaVifi_math_slice_root_width.spec#L8-L21). Known issue, [issue #47](https://github.com/Cyfrin/audit-2026-10-vifi/issues/47).

`ExitMath::optimalR`, the exact-input contraction solver, floors `b * b / 1e18` and `4 * A * exitF / 1e18` and multiplies their difference by `1e18` before the square root. `OracleGate::registerCurrency` accepts any nonzero genesis rate up to `uint128.max`, and the factory sets no arithmetic ceiling for this solver, so at a high admitted rate `b * b / 1e18` or that multiplication overflows and panics before the RT buy. The issue's high-rate fixture admits a WAD rate of `3.4e38` with a 2 USDC provision; there an issuer's exact-input contraction panics, and `MetaVifi::residualDepth` and the capacity readers built on the same solver revert at genesis, so a later forced realization or shortfall mark can revert too. Not established by this rule: the exits', the readers' and the realization's reverts, and the issue's low-rate half, where the floors erase the discriminant; #373's entry covers the same solver's floors.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-UT-203: for amounts of real widths and any rate of 128 bits, the exit root refuses only an exit with no real root.
// NOTE: The protocol rate is the core's own, not a gate print, so 128 bits bound it here; the amounts' widths are the
// definitions'.
rule utMvTheExitRootSizesEveryExitOfTheAdmittedWidths(env e, uint256 exitF, uint256 xR, uint256 yF, uint256 pR) {
    require(e.msg.value == 0, "SCOPE: no ether sent to a pure wrapper");
    require(exitF <= MV_ROOT_FIAT_WIDTH() && yF <= MV_ROOT_FIAT_WIDTH() && xR <= MV_ROOT_DOLLAR_WIDTH(),
        "SCOPE: the exit and the fiat reserve within the fiat width, the redemption-token reserve within the dollar's");
    require(pR <= MAX_INPUT_MATH_SLICE(), "SCOPE: the protocol rate within 128 bits");
    bool real = MV_EXIT_ROOT_IS_REAL(exitF, xR, yF, pR);

    _MetaVifiMath.optimalR@withrevert(e, exitF, xR, yF, pR);

    assert(pR != 0 && real => !lastReverted, "an exit with a real root is sized");
}
```

<img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Not decided after the fixes.

<a id="issue-audit-49"></a>

### `VifiUSDC::_accrueTimeFees` charges the management fee on the current NAV for the whole elapsed time with no cap, so a long-dormant vault can owe more fee than its NAV and refuse deposits ([issue #49](https://github.com/Cyfrin/audit-2026-10-vifi/issues/49))

Failing rule: [VU-UT-48](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_time_fee_cap.spec#L13-L27). Known issue, [issue #49](https://github.com/Cyfrin/audit-2026-10-vifi/issues/49).

`VifiUSDC::_accrueTimeFees` charges the current NAV for the full elapsed interval with no cap at the holders' equity, and `VifiUSDC::_settleFees` books what the free core float covers and carries the rest as a senior pending fee. In the issue's case a 100,000 USDC first deposit with a 25 bps entry fee leaves 99,750 USDC of float; after 51 uninterrupted years at the allowed 200 bps, an Owner `VifiUSDC::setFees` call accrues 101,745 USDC at the old rate, books 99,750 and leaves 1,995 pending. The holder's epoch then burns every share for zero obligation, because the fee-senior `VifiUSDC::liveNav` is zero, and `VifiUSDC::_priceDefined` refuses a new deposit until core NAV covers that fee. The witness waits 136 years at 1.11 % with no deposit, mint, fulfilment or fee change; one fee change then bills 151 % of the NAV. Not established by this rule: the epoch that burns the shares and the deposit refused after it.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// VU-UT-48: with no performance fee, a fee change's management accrual never charges more than its NAV.
// NOTE: The keeper's mark stays neutral, as in a vault with no activity, so the NAV read before the call is the one
// the fee is charged on. Checked on the fee change, with no performance fee.
rule utVuAManagementAccrualChargesAtMostTheNav(env e, uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) {
    setupVifiUSDCValidState(e);
    require(ghostVuPerfFeeBps16 == 0, "SCOPE: no performance fee is charged, so only the management fee accrues");

    mathint navBefore = liveNav(e);
    mathint billedBefore = (ghostVuPendingFees256 + ghostMvCvlTU256) * USDC_TO_WAD_VU_CVL() + ghostVuFeeDustWad256;

    setFees(e, entry, exit, mgmt, perf);

    mathint billed = (ghostVuPendingFees256 + ghostMvCvlTU256) * USDC_TO_WAD_VU_CVL() + ghostVuFeeDustWad256;
    assert(billed - billedBefore <= navBefore, "the accrual charges at most the NAV it is charged against");
}
```

<a id="fixed-issue-audit-49"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed, within a limit: carried fee dust is added after the cap, up to one raw unit past it.

<a id="issue-audit-50"></a>

### `VifiUSDC::_closeEpoch` releases to the core float the funded USDC that independently floored claims left undelivered, so the epoch's claimants never receive it ([issue #50](https://github.com/Cyfrin/audit-2026-10-vifi/issues/50))

Failing rule: [VU-HL-55](./specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level_epoch_close_release.spec#L18-L31). Known issue, [issue #50](https://github.com/Cyfrin/audit-2026-10-vifi/issues/50).

`VifiUSDC::fulfillEpoch` fixes and funds one aggregate USDC obligation, but claims round each controller's and each installment's payout down on its own. When all shares are marked claimed, `VifiUSDC::_closeEpoch` releases any funded, undelivered remainder to the core float, and the controllers cannot reclaim it. Two controllers can each hold a half-unit payout that floors to zero, and the permissionless `VifiUSDC::clearDust` discharges both and releases the funded unit; one controller's two positive installments can likewise be paid four of five funded units, so a dust-only fix falls short. Each demonstrated epoch loses one raw USDC unit. Not established by this rule: how far repeated epochs accumulate such residues, and any profitable extraction.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// VU-HL-55: a call that closes an epoch leaves none of the USDC the epoch was funded undelivered.
// NOTE: What a closing returns to the core is the funded USDC its claims did not deliver.
rule hlVuAClosedEpochHasDeliveredAllItWasFunded(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    setupVifiUSDCValidState(e);

    bool openBefore = ghostVuEpochClaimedShares256[ep] != ghostVuEpochSharesRequested256[ep];

    f(e, args);

    bool closes = openBefore && ghostVuEpochClaimedShares256[ep] == ghostVuEpochSharesRequested256[ep];
    assert(closes => ghostVuEpochDelivered256[ep] == ghostVuEpochPaid256[ep],
        "an epoch closes only once its claimants have been delivered all it was funded");
}
```

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Issue #50 is acknowledged and the code is kept: each claim still rounds down on its own, and what the claims leave undelivered is released to the float when the epoch closes.

<a id="issue-audit-54"></a>

### `VifiGovernance` lets the last Admin remove its own role, and `VifiUSDC::setFees` funds a priced epoch during the pause ([issue #54](https://github.com/Cyfrin/audit-2026-10-vifi/issues/54))

Failing rules: [GV-VT-02](./specs/VifiGovernance/VifiGovernance_properties_last_admin.spec#L9-L25), [VU-UT-49](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_fee_change_pause.spec#L14-L30). Known issue, [issue #54](https://github.com/Cyfrin/audit-2026-10-vifi/issues/54).

Three trusted role actions lack a local check, each harming only after the role holder's own action. The sole Admin can remove its own final `ADMIN_ROLE` grant through the inherited `AccessManager::renounceRole` or `AccessManager::revokeRole`; since the Admin administers its own role, no caller can then grant it again, complete a role binder or repair a role mapping. During a Guardian global pause, the Owner can call `VifiUSDC::setFees`, which reaches `VifiUSDC::_settleFees` and `VifiUSDC::_fund` with no pause check, so `MetaVifi::reserveFloat` can reserve float for a priced epoch and, once it is paid in full, advance `VifiUSDCStorage::settlementEpoch`, changing claim priority while cash payouts stay blocked. A Curator can also admit an `ssAMMHook` whose commitment lock makes `ssAMMHook::requestRemoveLiquidity` overflow. Not established by these rules: the `revokeRole` removal and the overflow.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// GV-VT-02: when one account holds the only ADMIN_ROLE grant, no call takes it away.
// NOTE: The Admin administers its own role, so once no account holds a grant no caller can grant it again.
rule vtGvTheOnlyAdminGrantSurvivesEveryCall(env e, method f, calldataarg args, address admin)
filtered { f -> !EXCLUDED_FUNCTION_GV(f) } {
    setupVifiGovernance(e);
    require(GV_THE_ONLY_ADMIN_GRANT(admin), "SCOPE: the account holds the only ADMIN_ROLE grant");
    require(ghostGvCalledSelector == to_bytes4(f.selector), "SAFE: the call's data opens with its selector");

    f(e, args);

    uint48 since;
    uint32 currentDelay;
    uint32 pendingDelay;
    uint48 effect;
    since, currentDelay, pendingDelay, effect = getAccess(e, ADMIN_ROLE(), admin);
    assert(since != 0, "the only ADMIN_ROLE grant is still held after the call");
}

// VU-UT-49: under the protocol pause, a fee change funds no epoch and leaves the settlement epoch where it is.
// NOTE: Funding reserves the core's float for the priced epoch and can move the claim order the pause holds still.
rule utVuAFeeChangeUnderThePauseFundsNoEpoch(env e, uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) {
    setupVifiUSDCValidState(e);
    require(VU_PROTOCOL_PAUSED(e), "SCOPE: the protocol pause holds");

    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);
    require(!ghostVuEpochFulfilled[settlement]
        || ghostVuEpochPaid256[settlement] < ghostVuEpochObligation256[settlement],
        "SAFE: _fund moves the settlement epoch past an epoch in the same call that pays it whole");
    mathint paidBefore = ghostVuEpochPaid256[settlement];

    setFees(e, entry, exit, mgmt, perf);

    assert(ghostVuEpochPaid256[settlement] == paidBefore && ghostVuSettlementEpoch64 == to_mathint(settlement),
        "a fee change under the pause pays no epoch and keeps the settlement epoch");
}
```

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Issue #54 is partially resolved, and each rule fails on its acknowledged remainder:

- [`GV-VT-02`](./specs/VifiGovernance/VifiGovernance_properties_last_admin.spec#L9-L25): the last Admin can still remove its own role (acknowledged).
- [`VU-UT-49`](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_fee_change_pause.spec#L14-L30): a fee change under the pause still funds an epoch (acknowledged, planned after the audit).

The fixed part, the 90-day bound on a hook's commitment lock, is outside these two rules.

<a id="issue-audit-55"></a>

### `VARQMath::_root` squares its linear coefficient in `uint256`, so at a high admitted rate an exact-output expansion overflows before any funds move ([issue #55](https://github.com/Cyfrin/audit-2026-10-vifi/issues/55))

Failing rule: [MV-UT-204](./specs/MetaVifi/MetaVifi_math_exit/MetaVifi_math_slice_root_width.spec#L23-L41). Known issue, [issue #55](https://github.com/Cyfrin/audit-2026-10-vifi/issues/55).

`VARQMath::netForFtOut` uses `VARQMath::_root` to find the USDC an exact-output expansion needs, and `_root` evaluates `b * b + 4 * a * c` in `uint256`, so a large positive coefficient panics before the core collects USDC or mints FT. A keeper-admitted configuration with a `3.4e38` WAD oracle rate, 2 USDC of provision, a 10% buffer, a `1e37` WAD premium and the token order `RT < FT < USDC` gives, for a valid `1e37` WAD FT request at the genesis reserves, `b = 6.20e38`, whose square alone passes `uint256.max`; the VARQ hook reverts before funds move. An exact-input expansion of 0.1 USDC in the same pool delivers more FT, without the exact-output guarantee an integration may need. Not established by this rule: the hook's revert itself, the issue's own 1e37 request, which lies above the rule's fiat width (the same panic stands at a 1e36 request), and any live deployment at such a rate.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-UT-204: at real widths and a reference rate the gate admits, the exact-output net is computed for every target.
// NOTE: The gate admits a rate r only with 1e18 < r < 100000e18 (OracleGate._admitted, at registration, poke and
// reset). The last two scopes keep the root's divisors above zero: its leading coefficient and the reserve at a crossing.
rule utMvTheExactOutNetIsComputedForEveryTargetOfTheAdmittedWidths(env e, uint256 ftOut, uint256 oR, uint256 lam,
    uint256 budget, uint256 sR, uint256 xR, uint256 yF)
{
    require(e.msg.value == 0, "SCOPE: no ether sent to a pure wrapper");
    require(ftOut <= MV_ROOT_FIAT_WIDTH() && yF <= MV_ROOT_FIAT_WIDTH() && budget <= MV_ROOT_DOLLAR_WIDTH()
        && sR <= MV_ROOT_DOLLAR_WIDTH() && xR <= MV_ROOT_DOLLAR_WIDTH(),
        "SCOPE: the target and the fiat reserve within the fiat width, the headroom, supply and reserve the dollar's");
    require(lam <= MV_ROOT_FUNDING_WIDTH(), "SCOPE: the funding rate within its width, about 74 times par");
    require(oR > 10^18 && oR < 100000 * 10^18, "SCOPE: the reference rate in the gate's admitted range");
    require(oR * lam >= 10^18, "SCOPE: the reference and funding rates leave the leading coefficient above zero");
    require(xR > 0, "SCOPE: the vpAMM holds redemption tokens");

    _MetaVifiMath.netForFtOut@withrevert(e, ftOut, oR, lam, budget, sR, xR, yF);

    assert(!lastReverted, "the exact-output net is computed");
}
```

<img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Passed after the fixes; the fix is not confirmed yet.

<a id="issue-audit-56"></a>

### `VifiUSDC::redeem` and `VifiUSDC::withdraw` accept the vault itself as the payout receiver, so a claim closes while its USDC stays in the vault's own balance ([issue #56](https://github.com/Cyfrin/audit-2026-10-vifi/issues/56))

Failing rule: [VU-RV-49](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_vault_receiver.spec#L19-L33). Known issue, [issue #56](https://github.com/Cyfrin/audit-2026-10-vifi/issues/56).

`VifiUSDC::redeem` and `VifiUSDC::withdraw` accept the vault as the payout receiver. Their delivery marks the shares claimed, lowers the fixed obligation, draws USDC from the core and sends it to the receiver; when that receiver is `address(this)`, the claim closes while its payout sits in the vault's own token balance. The vault has no reassignment or sweep for that cash, and a later deposit forwards only the depositor's new assets to the core, so a controller or an approved operator can strand the whole payout it sends there. The loss is limited to that claimant's payout, and the caller needs claim authority. Not established by this rule: that the payout stays outside the float after later deposits, and who bears it.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// VU-RV-49: a redemption or withdrawal claim naming the vault as its receiver is refused: no one takes that payout.
rule rvVuAClaimRefusesTheVaultAsReceiver(env e, bool byShares, uint256 amount, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    bool vaultReceiver = receiver == currentContract;

    if (byShares) {
        redeem@withrevert(e, amount, receiver, controller);
    } else {
        withdraw@withrevert(e, amount, receiver, controller);
    }
    bool reverted = lastReverted;

    assert(vaultReceiver => reverted, "a claim never pays the vault itself");
}
```

<a id="fixed-issue-audit-56"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed on the reported path.

<a id="issue-44"></a>

### `ssAMMHook::_moveLegs` pays both legs of an exit in one call, so an rwaFiat that refuses its owner strands the FT leg too ([known issue #44](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#3-open-known-weaknesses-tracked-as-feat--design-issues))

Failing rules: [SS-UT-23](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests_refusing_fiat.spec#L25-L47), [SS-UT-24](./specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_unit_tests_refusing_fiat.spec#L49-L69). [Known issue #44](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#3-open-known-weaknesses-tracked-as-feat--design-issues).

`removeLiquidity` and `claimBook` pay FT and rwaFiat in one `_moveLegs` call. A frozen / blacklisting rwaFiat therefore strands the FT leg too. Not established by these rules: when the stranded FT can be paid, which turns on the rwaFiat's issuer.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// SS-UT-23: a ripe owner's payout pays the FT leg even when the rwaFiat refuses to pay that owner.
// NOTE: The ripe exit's revert rule proves this payout completes when both legs pay, so the refusal is the one left.
rule utSsARipePayoutPaysTheFtLegWhenTheRwaFiatRefuses(env e, address owner, bool fiatIsZero,
    BaseCustomAccounting.RemoveLiquidityParams params)
{
    setupssAMMHookValidState(e);

    address ft = ssFtLeg(fiatIsZero);
    address fiat = ssFiatLeg(fiatIsZero);
    mathint ftSlice;
    mathint fiatSlice;
    ftSlice, fiatSlice = ssLegSlices(fiatIsZero, ghostSsPendingShares256[owner]);
    bool inScope = ssRipePayout(e, owner, params) && ssAGuarantorsOwnAccount(owner)
        && SS_BOTH_SLICES_MOVE(ftSlice, fiatSlice)
        && ghostSsLegRefusesTo[fiat][owner] && !ghostSsLegRefusesTo[ft][owner];
    mathint ftBefore = ghostERC20Balances128[ft][owner];

    _ssAMMHook.removeLiquidity@withrevert(e, params);
    bool reverted = lastReverted;

    assert(inScope => !reverted && ghostERC20Balances128[ft][owner] == ftBefore + ftSlice,
        "the FT slice reaches the owner whose rwaFiat refuses them");
}

// SS-UT-24: a book claim pays the owner's FT leg even when the rwaFiat refuses to pay that owner.
// NOTE: The scope keeps claimBook's other revert sites within the code's widths, so the refusal is the one left.
rule utSsABookClaimPaysTheFtLegWhenTheRwaFiatRefuses(env e, address owner, bool fiatIsZero) {
    setupssAMMHookValidState(e);

    address ft = ssFtLeg(fiatIsZero);
    address fiat = ssFiatLeg(fiatIsZero);
    mathint ftSlice;
    mathint fiatSlice;
    ftSlice, fiatSlice = ssLegSlices(fiatIsZero, ghostSsShares256[owner] + ghostSsPendingShares256[owner]);
    bool inScope = ssBookClaimFits(e, owner) && ssAGuarantorsOwnAccount(owner)
        && SS_BOTH_SLICES_MOVE(ftSlice, fiatSlice)
        && ghostSsLegRefusesTo[fiat][owner] && !ghostSsLegRefusesTo[ft][owner];
    mathint ftBefore = ghostERC20Balances128[ft][owner];

    _ssAMMHook.claimBook@withrevert(e, owner);
    bool reverted = lastReverted;

    assert(inScope => !reverted && ghostERC20Balances128[ft][owner] == ftBefore + ftSlice,
        "a closed book's FT slice reaches the owner whose rwaFiat refuses them");
}
```

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Known issue #44 is still open on the fixed code: an rwaFiat that refuses its owner still strands the FT leg of the same payout.

<a id="issue-265"></a>

### `AirlockLib::pushvpAMM` re-opens a drained vpAMM pool at the price it was drained at ([known issue #265](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#265--p7-re-opens-a-drained-vpamm-pool-at-stale-price))

Failing rule: [MV-UT-142](./specs/MetaVifi/MetaVifi_high_level_depth/MetaVifi_high_level_depth_addition_drained_pool.spec#L7-L27). [Known issue #265](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#265--p7-re-opens-a-drained-vpamm-pool-at-stale-price).

Once `X_R = 0`, the canon has P7 park the whole mint and never open a pool. `AirlockLib.pushvpAMM` only returns early when the offered slice buys zero liquidity, and a v4 pool keeps slot0 after liquidity leaves, so P7 re-opens the pool at the price it was drained at. It is reachable only at exactly zero position liquidity. Not established by this rule: that no other state re-opens the pool, and what a swap at the stale price then costs.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-UT-142: a depth addition on a drained pool pools nothing and leaves the pool without liquidity.
// NOTE: At the drained point: no position, xR 0, the registration's price kept.
rule utMvDepthAdditionOnADrainedPoolPoolsNothing(env e, bytes32 id, uint256 usdcFromHub) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    mvPinDrainedPoint(e);

    address pm = _MetaVifi.poolManager();
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));

    uint256 rPooled;
    uint256 fPooled;
    rPooled, fPooled = _MetaVifi.addDepth(e, id, usdcFromHub);

    assert(rPooled == 0 && fPooled == 0 && ghostPoolManagerLiquidity128[pm][pid] == 0
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 0,
        "a depth addition on a drained pool pools nothing");
}
```

<img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Not decided after the fixes.

<a id="issue-277"></a>

### `ssAMMHook::_beforeInitialize` admits any opener, so anyone can bind a newly mined hook before the factory opens its pool ([known issue #277](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#277--ssamm-hook-initialize-front-run))

Failing rule: [SS-RV-37](./specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound_opener.spec#L19-L52). [Known issue #277](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#277--ssamm-hook-initialize-front-run).

`ssAMMHook._beforeInitialize` accepts any sender. Anyone can initialize a junk key naming a freshly mined hook, binding it and making the factory's own initialize revert `AlreadyInitialized`. It is a repeatable DoS on currency admission with no funds at risk; `VARQHook` and `vpAMMHook` already restrict to the bound factory. Not established by this rule: the factory's revert after a stranger binds the hook.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// SS-RV-37: the ssAMM pool admits one opener only: of two distinct senders, from one state, one is refused.
rule rvSsThePoolAdmitsOneOpenerOnly(env e1, env e2, address s1, address s2, PoolIdLibrary.PoolKey key1,
    PoolIdLibrary.PoolKey key2, uint160 p1, uint160 p2)
{
    setupssAMMHook(e1);
    address poolManager = _ssAMMHook.poolManager();
    bool admissible = e1.msg.value == 0 && e2.msg.value == 0
        && e1.msg.sender == poolManager && e2.msg.sender == poolManager && ghostSsPoolKeyHooks == 0
        && SS_IS_A_TOKEN_LEG(key1.currency0, poolManager) && SS_IS_A_TOKEN_LEG(key1.currency1, poolManager)
        && SS_IS_A_TOKEN_LEG(key2.currency0, poolManager) && SS_IS_A_TOKEN_LEG(key2.currency1, poolManager)
        && key1.currency0 != _HelperCVL && key1.currency1 != _HelperCVL
        && key2.currency0 != _HelperCVL && key2.currency1 != _HelperCVL;
    require(ssKeyAsV4Dispatches(key1) && ssKeyAsV4Dispatches(key2),
        "TRUSTED: v4's initialize checks currency order, spacing range and fee, then calls only the hook a key names");

    address currencyZero = ghostSsPoolKeyCurrencyZero;
    address currencyOne = ghostSsPoolKeyCurrencyOne;
    mathint fee = ghostSsPoolKeyFee24;
    mathint tickSpacing = ghostSsPoolKeyTickSpacing24;
    address hooks = ghostSsPoolKeyHooks;
    mathint scaleZero = ghostSsWadScaleZero64;
    mathint scaleOne = ghostSsWadScaleOne64;
    address opener = ghostSsInitializer;
    storage init = lastStorage;

    _ssAMMHook.beforeInitialize@withrevert(e1, s1, key1, p1) at init;
    bool reverted1 = lastReverted;

    ssRestoreTheOpeningGhosts(currencyZero, currencyOne, fee, tickSpacing, hooks, scaleZero, scaleOne, opener);
    _ssAMMHook.beforeInitialize@withrevert(e2, s2, key2, p2) at init;
    bool reverted2 = lastReverted;

    assert(admissible && s1 != s2 => reverted1 || reverted2, "the ssAMM pool admits one opener only");
}
```

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Known issue #277 is still open on the fixed code: anyone can still initialize a pool on a newly mined ssAMM hook and bind the hook before the factory does.

<a id="issue-278"></a>

### `ViFiFactory::createCurrency` admits a VARQ hook on the getters it reports about itself and reads no code hash, so a look-alike contract passes as the genuine hook ([known issue #278](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#278--factory-trusts-a-hooks-self-reported-getters))

Failing rule: [VF-UT-05](./specs/ViFiFactory/ViFiFactory_create_currency_code_hash.spec#L5-L13). [Known issue #278](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#278--factory-trusts-a-hooks-self-reported-getters).

`ViFiFactory` and `AirlockLib` admit VARQ / ssAMM / vpAMM hooks on permission bits plus self-reported `metaVifi()`, `usdc()`, `poolKey()`, with no `extcodehash` / factory-CREATE2 check. A look-alike contract mined at the right address bits passes. A careless or compromised Curator could register a VARQ hook returning a `(+in, 0)` delta that keeps every swap's input. Not established by this rule: the ssAMM and vpAMM hooks' admission, and what a look-alike hook then does with swaps.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// VF-UT-05: a completed createCurrency at the NGN point read the VARQ hook's code hash.
rule utVfACompletedCreationAtTheNgnPointReadTheVarqHookCodeHash(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);
    require(!ghostVfCodeHashRead[p.varqHook], "SAFE: the mark starts clear, before any code hash is read");

    createCurrency(e, p);

    assert(ghostVfCodeHashRead[p.varqHook], "the factory checks the code the VARQ hook runs");
}
```

<img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Not decided after the fixes.

<a id="issue-316"></a>

### `AycLib::_answer` decodes a venue's value read outside its `try`, so a venue that answers in fewer than 32 bytes reverts `AycLib::status` ([known issue #316](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#316--short-return-data-from-a-venue-bricks-callers))

Failing rule: [MV-RV-151](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_status_short_return.spec#L31-L43). [Known issue #316](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#316--short-return-data-from-a-venue-bricks-callers).

`AycLib` reads venues with `try ... returns (uint256)` (`_answer`, `read`, `_withdrawableNow`, `fund`), and ABI decoding happens outside the `try`. A venue returning < 32 bytes therefore reverts the caller instead of reaching `catch`. One such venue blocks every mark, `aycStatus` read and payout that reaches it. Not established by this rule: the mark and payout paths, which reach the same decode through `_answer`.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-RV-151: a venue whose value read returns under 32 bytes never makes status revert.
// NOTE: One listed stand-in and one short-return venue, every amount under 2^128.
rule rvMvAShortValueReturnNeverRevertsStatus(env e) {
    setupMvVenueStatus(e);
    bool listed = mvShortReturnListed();
    bool small = mvShortReturnSmall();

    _AycStatus.status@withrevert(e);
    bool reverted = lastReverted;

    assert(listed && small && e.msg.value == 0 => !reverted,
        "a short answer from a venue never reverts the status call");
}
```

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Known issue #316 is still open on the fixed code: a venue that answers its value read in fewer than 32 bytes still reverts `AycLib::status`.

<a id="issue-318"></a>

### `AycLib::readState` keeps a venue silent past its `freezeWindow` at its whole watermark, and no path writes that watermark down ([known issue #318](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#3-open-known-weaknesses-tracked-as-feat--design-issues))

Failing rule: [MV-UT-158](./specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_status_silent_window.spec#L27-L38). [Known issue #318](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#3-open-known-weaknesses-tracked-as-feat--design-issues).

A permanently silent venue stays priced at its watermark after `freezeWindow`, and there is no write-down path. Not established by this rule: the loss shifting to the holders who stay, up to the venue's exposure cap.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-UT-158: a venue silent past its freeze window counts below its watermark.
rule utMvAVenueSilentPastItsFreezeWindowCountsBelowItsWatermark(env e) {
    setupMvVenueStatus(e);
    requireVenueAsFreezeWindowOver(e);

    uint256 value;
    bool trusted;
    value, trusted = _AycStatus.readOf(e, _AycVenueA);

    assert(!trusted => to_mathint(value) < to_mathint(ghostMvSilentWindowMarked256[_AycVenueA]),
        "after the window, a silent venue's count falls under its watermark");
}
```

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Known issue #318 is still open on the fixed code: a venue silent past its freeze window still counts at its whole watermark.

<a id="issue-319"></a>

### `WaterfallLib::_markGain` books any read rise its backing covers in one mark, with no gain-rate bound, so one `markYield` can lift a venue's watermark as far as its gain ceiling allows ([known issue #319](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#3-open-known-weaknesses-tracked-as-feat--design-issues))

Failing rule: [MV-UT-157](./specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_waterfall_slice_gain_rate.spec#L8-L21). [Known issue #319](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#3-open-known-weaknesses-tracked-as-feat--design-issues).

There is no move budget on the collateral mark: one `markYield` can book any gain the ceiling allows. `fulfillEpoch` prices it in the same transaction. Not established by this rule: the time since the venue's last mark, which it does not read, and an epoch strike in the same transaction pricing the booked gain.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-UT-157: a mark books on a venue at most seven days of gain at 50 % a year on its watermark.
// NOTE: One listed venue whose read is at most twice its watermark.
rule utMvAMarkBooksAtMostAWeekAtTheTopGainRate(env e, uint256 aU, uint256 tU) {
    bool one = _WaterfallMark.venueCount() == 1;
    address v0 = _WaterfallMark.venueAt(0);
    mathint w0 = _WaterfallMark.watermarkOf(v0);
    mathint read = ghostWfVenueValue[v0];

    _WaterfallMark.markYield(e, aU, tU);
    mathint booked = _WaterfallMark.watermarkOf(v0) - w0;

    assert(one && read <= 2 * w0 => booked * 730 <= w0 * 7,
        "no single mark lifts a watermark past a week at the top gain rate");
}
```

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Known issue #319 is still open on the fixed code: one mark can still book any gain the venue's gain ceiling allows.

<a id="issue-331"></a>

### `VifiUSDC::supportsInterface` does not claim the ERC-7575 interface id, which ERC-7540 asks a conforming vault to claim ([known issue #331](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#331--erc-7575-interface-id-not-claimed-medium-audit-m01))

Failing rule: [VU-UT-28](./specs/vault/VifiUSDC/VifiUSDC_unit_tests/VifiUSDC_unit_tests_erc7575_interface.spec#L7-L10). [Known issue #331](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#331--erc-7575-interface-id-not-claimed-medium-audit-m01).

ERC-7540 requires `supportsInterface(0x2f0a18c5)` to return true. `VifiUSDC.supportsInterface` returns false for it, though every selector is implemented. Integrators that check the id reject the vault. Not established by this rule: what an integrator does on that answer.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// VU-UT-28: the vault claims the ERC-7575 interface id, as ERC-7540 asks of a conforming vault.
rule utVuTheVaultClaimsTheErc7575InterfaceId() {
    assert(supportsInterface(to_bytes4(0x2f0a18c5)), "the vault claims the ERC-7575 interface id");
}
```

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Known issue #331 is still open on the fixed code: the vault still does not claim the ERC-7575 interface id.

<a id="issue-332"></a>

### `VifiUSDC::fulfillEpoch` charges the exit fee in force at the strike, so an exit-fee change reaches shares already queued ([known issue #332](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#332--exit-fee-change-applies-to-queued-requests-medium-audit-m02))

Failing rule: [VU-UT-31](./specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_unit_tests_exit_fee_queued.spec#L19-L46). [Known issue #332](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#332--exit-fee-change-applies-to-queued-requests-medium-audit-m02).

Requests are irrevocable, but `setFees` has no delay and `fulfillEpoch` charges the exit fee in force at fulfilment. A raise from 25 bps to the 100 bps cap hits shares already queued. `setEpochTiming` already guards open epochs; the exit fee does not. Not established by this rule: the raise the issue describes.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// VU-UT-31: an exit-fee change never changes what shares already queued in a redemption request are paid.
rule utVuAnExitFeeChangeLeavesQueuedSharesAtTheirRequestFee(env e1, env e2, env e3, uint256 shares,
    address controller, address owner, uint16 entryBps, uint16 exitBps, uint16 mgmtBps, uint16 perfBps)
{
    setupVifiUSDCValidState(e1);
    setupVifiUSDCLaterCallEnv(e2);
    setupVifiUSDCLaterCallEnv(e3);
    require(e1.block.timestamp <= e2.block.timestamp && e2.block.timestamp <= e3.block.timestamp,
        "SCOPE: the request, the fee change and the fulfilment, in time order");

    // The getter's load binds the fee mirror to storage before it is read.
    uint16 entryNow; uint16 exitNow; uint16 mgmtNow; uint16 perfNow;
    entryNow, exitNow, mgmtNow, perfNow = fees(e1);
    mathint feeAtRequest = exitNow;

    uint256 requested = requestRedeem(e1, shares, controller, owner);
    uint64 epoch = require_uint64(requested);
    bool onlyThisRequest = ghostVuEpochSharesRequested256[epoch] == to_mathint(shares);
    setFees(e2, entryBps, exitBps, mgmtBps, perfBps);
    bool settlesTheRequest = ghostVuSettlementEpoch64 == to_mathint(epoch);

    fulfillEpoch(e3);

    mathint gross = ghostVuEpochSharesRequested256[epoch] * ghostVuEpochPE256[epoch] / SHARE_PRICE_TO_USDC_VU_CVL();
    assert(onlyThisRequest && settlesTheRequest
        => ghostVuEpochObligation256[epoch] == gross - gross * feeAtRequest / BPS_VU_CVL(),
        "a queued request is paid at the exit fee of its request");
}
```

<img src="./assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16"> Violated after the fixes. Known issue #332 is still open on the fixed code: an exit-fee change still reaches shares already queued.

<a id="issue-334"></a>

### `VifiUSDC::requestRedeem` files a request under the zero address as controller, whose claim no caller can collect ([known issue #334](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#334--zero-controller-in-requestredeem-low-audit-l01))

Failing rule: [VU-RV-46](./specs/vault/VifiUSDC/VifiUSDC_reverts/VifiUSDC_reverts_zero_controller.spec#L19-L29). [Known issue #334](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#334--zero-controller-in-requestredeem-low-audit-l01).

`requestRedeem` accepts `controller == address(0)`, and `_authorized` can never pass for it. The claim is uncollectable. Only the share owner can cause it. Not established by this rule: the epoch the issue says stays open, with its reservation and part of `outstandingObligation` locked.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// VU-RV-46: a redemption request naming the zero address as its controller is refused, since nobody could claim it.
rule rvVuRequestRedeemRefusesTheZeroController(env e, uint256 shares, address controller, address owner) {
    setupVifiUSDCValidState(e);

    bool noController = controller == 0;

    requestRedeem@withrevert(e, shares, controller, owner);
    bool reverted = lastReverted;

    assert(noController => reverted, "a request no controller can ever claim is never filed");
}
```

<a id="fixed-issue-334"></a><img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Passed after the fixes. Fix confirmed on the reported path. Confirmed by [`VU-RC-03`](./specs/vault/VifiUSDC/VifiUSDC_access_and_reach/VifiUSDC_reachability.spec#L37-L45).

<a id="issue-373"></a>

### `ExitMath::optimalR` rounds its square and root down, so an exact-in exit can be sized past its root and revert with `ExerciseShortfall` ([known issue #373](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#373--1-wei-exerciseshortfall-on-exact-in-contraction))

Failing rule: [MV-UT-139](./specs/MetaVifi/MetaVifi_math_exit/MetaVifi_math_slice_exit_root.spec#L7-L17). [Known issue #373](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#373--1-wei-exerciseshortfall-on-exact-in-contraction).

In `VARQLib._exit`, `ExitMath.optimalR` floors the root, the v4 exact-out buy rounds `fIn` up by up to 1 wei, and `required = mulDiv(optR, rate, 1e18)` has no tolerance. At low rates (TTD 6.8, BRL-like 5) ~1-10% of exact-in sizes revert short by exactly 1 wei. No funds are at risk; it affects routers that cannot adjust size. Not established by this rule: the revert itself, the exact-out rounding and missing tolerance the issue names, and the share of exact-in sizes that revert at low rates.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-UT-139: an exit's size is at most the exact smaller root of its equation, below the RT reserve.
// NOTE: The equation is the exit's times (xR - R) * 1e18.
rule utMvAnExitsSizeIsAtMostTheExactSmallerRoot(env e, uint256 exitF, uint256 xR, uint256 yF, uint256 pR) {
    mathint r = _MetaVifiMath.optimalR(e, exitF, xR, yF, pR);
    mathint b = 10^18 * (exitF + yF) + pR * xR;
    bool inBand = exitF <= MAX_INPUT_MATH_SLICE() && xR <= MAX_INPUT_MATH_SLICE() && yF <= MAX_INPUT_MATH_SLICE()
        && pR <= MAX_INPUT_MATH_SLICE();

    assert(inBand => pR * r * r - b * r + 10^18 * exitF * xR >= 0 && 2 * pR * r <= b,
        "the size is at most the exact smaller root");
}
```

<img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Not decided after the fixes.

<a id="issue-375"></a>

### `OtcLib` fills both directions at the oracle rate plus the premium, so a round trip across a downward print pays out more USDC than it took ([known issue #375](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#375--otc-fill-on-both-sides-of-a-fresh-oracle-print-medium))

Failing rule: [MV-UT-141](./specs/MetaVifi/MetaVifi_otc_round_trip/MetaVifi_otc_slice_round_trip_print.spec#L8-L27). [Known issue #375](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#375--otc-fill-on-both-sides-of-a-fresh-oracle-print-medium).

`OtcLib` prices forward and reverse fills at the same `rateSource.rate(ccy) + premiumLimit`, with no spread. Attack: expand (forward fill at `oR_old + L`), publish the new genuine print, contract (reverse fill at `oR_new + L`); `OracleZk.publishRate` / `OracleGate.poke` accept a print mid-transaction. The hub pays `usdIn * ((oR_old + L)/(oR_new + L) - 1)` per print, given OTC on and a downward print larger than the premium. Not established by this rule: a print accepted between the two fills in one transaction; the rule's model sets the rate directly.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-UT-141: an OTC round trip across one print in the same block pays out no more USDC than it took.
// NOTE: One print moves the model's rate within the widest band, in one block.
rule utMvAnOtcRoundTripAcrossAPrintPaysOutNoMoreThanItTook(env e, bytes32 ccy, uint256 usdIn, uint256 printRate) {
    address gate = _OtcSlice.rateSourceOf(ccy);
    mathint rateBefore = ghostOgCvlRate256[gate][ccy];

    uint256 filledIn;
    uint256 ftOut;
    filledIn, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    ghostOgCvlRate256[gate][ccy] = printRate;

    uint256 filledBack;
    uint256 usdcOut;
    filledBack, usdcOut = _OtcSlice.tryReverse(e, ccy, ftOut);

    mathint move = printRate > rateBefore ? printRate - rateBefore : rateBefore - printRate;
    assert(move * 10000 <= rateBefore * 2500 && filledBack == ftOut => usdcOut <= filledIn,
        "a round trip across one print pays out at most the USDC it took");
}
```

<img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Not decided after the fixes.

<a id="issue-376"></a>

### `AycLib::fund` erases an unmarked loss when a payout empties its venue ([known issue #376](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#376--emptying-a-venue-erases-an-unmarked-loss-and-freezes-the-vault-low))

Failing rules: [MV-VS-02](./specs/MetaVifi/MetaVifi_state/MetaVifi_valid_state.spec#L13-L26), [MV-VS-82](./specs/MetaVifi/MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec#L13-L20). [Known issue #376](https://github.com/Cyfrin/audit-2026-10-vifi/blob/report/docs/known-issues.md#376--emptying-a-venue-erases-an-unmarked-loss-and-freezes-the-vault-low).

When a payout pulls a venue to zero principal, `AycLib.fund` zeroes `marked[venue]` even if the venue holds an unmarked loss, and `WaterfallLib._markLoss` can then never book it. `deposit`, `mint` and `fulfillEpoch` revert `Vault__LossNotMarked` until other yield or a donation fills the gap. Any payer (contraction, vault claim, `claimRent`, `claimFiat`) can trigger it after a real venue loss and before anyone calls `markYield`; a 1-raw-unit rounding residual is enough. Not established by these rules: the vault freeze the issue describes, and a payout through contraction.

<img src="./assets/status/violation-fixed.svg" alt="✖️" title="Violated before the fixes" width="16" height="16"> Violated before the fixes:

```solidity
// MV-VS-02: the protocol's USDC and watermarks cover its float, manager purse and the currency's USDC books.
invariant custodySlackNonNegative(env e)
    ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi]
        + ghostMvAycMarked256[ghostMvVenueOne] + ghostMvAycMarked256[ghostMvVenueTwo]
        >= ghostMvAU256 + ghostMvTU256 + MV_REGISTERED_USDC_BOOKS()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listVenuesAreListed(e);
        requireInvariant listedVenueInList(e);
        requireInvariant unlistedVenueHasNoWatermark(e);
        requireInvariant venueListUnique(e);
    }
}

// MV-VS-82: the protocol's USDC and watermarks cover its float, manager purse and both currencies' USDC books.
invariant custodySlackNonNegativeAcrossCurrencies(env e)
    ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi]
        + ghostMvAycMarked256[ghostMvVenueOne] + ghostMvAycMarked256[ghostMvVenueTwo]
        >= ghostMvAU256 + ghostMvTU256 + MV_REGISTRY_USDC_BOOKS()
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) { SETUP_MV(e, eFunc); }
}
```

<img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Not decided after the fixes. The audit reports it as [issue #33](https://github.com/Cyfrin/audit-2026-10-vifi/issues/33).

---

## Reproducing the Results

The Certora Prover can be run either remotely (using Certora's cloud infrastructure) or locally (building from source). Both modes share the same initial setup steps.

### Prerequisites

The instructions below are for Ubuntu 24.04. For step-by-step installation details refer to this setup [tutorial](https://alexzoid.com/first-steps-with-certora-fv-catching-a-real-bug#heading-setup).

1. Install Java (tested with JDK 21)

```bash
sudo apt update
sudo apt install default-jre
java -version
```

2. Install [pipx](https://pipx.pypa.io/): installs Python CLI tools in isolated environments, avoiding dependency conflicts

```bash
sudo apt install pipx
pipx ensurepath
```

3. Install Certora CLI, pinned to the prover version the results were produced with

```bash
pipx install certora-cli==8.19.2
```

4. Install solc-select and the Solidity compiler version required by the project

```bash
pipx install solc-select
solc-select install 0.8.30
solc-select use 0.8.30
```

5. Create a versioned solc symlink for Certora. Configuration files reference the compiler as `solc0.8.30` (without dashes), but solc-select only creates a generic `solc` binary. Create the symlink so Certora can find it:

```bash
mkdir -p ~/.local/bin
ln -sf ~/.solc-select/artifacts/solc-0.8.30/solc-0.8.30 ~/.local/bin/solc0.8.30
```

Verify `~/.local/bin` is in your `PATH`. If not, add it:

```bash
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
source ~/.bashrc
```

Finally, from the repository root, pull the library dependencies the build imports:

```bash
git submodule update --init --recursive
```

### Remote Execution

1. Set up Certora key. You can get a free key through the Certora [Discord](https://discord.gg/certora) or on their website. Once you have it, export it:

```bash
echo "export CERTORAKEY=<your_certora_api_key>" >> ~/.bashrc
```

> **Note:** If a local prover is installed (see below), it takes priority. To force remote execution, add the `--server production` flag:
> ```bash
> certoraRun certora/confs/oracle/OracleZk/valid_state.conf --server production
> ```

### Local Execution

Follow the full build instructions in the [CertoraProver repository (v8.19.2)](https://github.com/Certora/CertoraProver/tree/8.19.2). Once the local prover is installed it takes priority over the remote cloud by default. Tested on Ubuntu 24.04.

1. Install prerequisites

```bash
# JDK 19+
sudo apt install openjdk-21-jdk

# SMT solvers (z3 and cvc5 are required, others are optional)
# Download binaries and place them in PATH:
#   z3:   https://github.com/Z3Prover/z3/releases
#   cvc5: https://github.com/cvc5/cvc5/releases

# LLVM tools
sudo apt install llvm

# Rust 1.81.0+
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
cargo install rustfilt

# Graphviz (optional, for visual reports)
sudo apt install graphviz
```

2. Set up build output directory

```bash
export CERTORA="$HOME/CertoraProver/target/installed/"
mkdir -p "$CERTORA"
export PATH="$CERTORA:$PATH"
```

3. Clone and build

```bash
git clone --recurse-submodules https://github.com/Certora/CertoraProver.git
cd CertoraProver
git checkout tags/8.19.2
./gradlew assemble
```

4. Verify the installation

```bash
certoraRun.py -h
```

### Running the Suites

Run from the repository root, the directory that holds `src/` and `certora/`. The confs share one solver profile through [`certora/confs/_base.conf`](./confs/_base.conf): a heap of 48 GB, up to 16 concurrent rules and an SMT budget of 7200 seconds per query, so a workstation run wants `java_args` and `max_concurrent_rules` lowered first. Some configurations override that profile (concurrent rules, precise bitwise operations); each states its own in its conf file.

Run a configuration from the repository root by its path, for example:

```bash
certoraRun certora/confs/MetaVifi/MetaVifi_access_and_reach/access_control.conf
```

Every configuration runs whole, with no further flag. The folders below hold them, one scene each:

- [MetaVifi](./confs/MetaVifi): 454 confs
- [ERC4626Adapter](./confs/ayc/ERC4626Adapter): 14 confs
- [SusdsAdapter](./confs/ayc/SusdsAdapter): 17 confs
- [OracleGate](./confs/oracle/OracleGate): 23 confs
- [OracleGate_LinkedOracleZk](./confs/oracle/OracleGate_LinkedOracleZk): 12 confs
- [OracleZk](./confs/oracle/OracleZk): 9 confs
- [ssAMMHook](./confs/hooks/ssAMMHook): 25 confs
- [MetaVifi_LinkedssAMMHook](./confs/MetaVifi_LinkedssAMMHook): 26 confs
- [VifiUSDC](./confs/vault/VifiUSDC): 108 confs
- [ViFiFactory](./confs/ViFiFactory): 11 confs
- [VifiGovernance](./confs/VifiGovernance): 4 confs
- [SplitLeg](./confs/tokens/SplitLeg): 6 confs

A rule's verdict is the line under its own name; its rule_not_vacuous line reading violated means the rule's body is reachable, the good case.

---

## Source Modifications

Three source files are verified on a patched copy in `certora/munged/`, because the Prover cannot read one comparison in the first as written, cannot place one storage slot in the second, and cannot call a private function of the third from a harness; `src/` itself is left untouched. Every changed or added line is marked `// FV:`, and a script beside each copy rebuilds it from its source in memory and fails when either file moves. The OracleZk copy is compiled by the OracleZk scenes; the OtcLib copy by every scene that builds OtcLib, because `certora/confs/_base.conf` maps `src/lib/OtcLib.sol` to it; the ExitMath copy only by the harness `certora/harnesses/ExitMathShiftHarness.sol`.

| Source file | What changed | Why | Patched copy | Check script | Guide |
|---|---|---|---|---|---|
| `src/oracle/OracleZk.sol` | `publishRate`'s provider check calls a helper, `_isHttp`, that compares the provider's bytes with `http` instead of comparing keccak256 hashes | the Prover's hash of the provider's bytes never equals the constant the compiler folds for `keccak256("http")`, so on the source every proof is refused at the provider check | [OracleZk.sol](./munged/oracle/OracleZk.sol#L141-L145) | [check_oracle_zk.py](./munged/check_oracle_zk.py) | [Patched copies](../certora_docs/DEVELOPER-GUIDE.md#patched-copies) |
| `src/lib/OtcLib.sol` | `OTC_STORAGE_LOCATION`, the client's ERC-7201 expression `keccak256(abi.encode(uint256(keccak256("vifi.storage.OtcLib")) - 1)) & ~bytes32(uint256(0xff))`, is written as its value (two lines, each marked `// FV:`) | the Prover's storage analysis cannot place a slot the code computes at run time, and then refuses every hooked rule that reaches the observer word; the struct at that slot also holds the desk's per-currency totals, which every fill reads and writes | [OtcLib.sol](./munged/lib/OtcLib.sol#L84-L85) | [check_otc_lib.py](./munged/check_otc_lib.py) | [Patched copies](../certora_docs/DEVELOPER-GUIDE.md#patched-copies) |
| `src/math/ExitMath.sol` | `_shiftUp` is `internal` instead of `private` (one line, marked `// FV:`); every other line keeps its text and its number | a private function cannot be called from a harness; as internal, the harness calls the code's own body, and MV-UT-246 checks that this body is the value over 2^shift rounded up | [ExitMath.sol](./munged/math/ExitMath.sol#L84) | [check_exit_math.py](./munged/check_exit_math.py) | [Patched copies](../certora_docs/DEVELOPER-GUIDE.md#patched-copies) |

The patched copies linked above show the changes line by line.

---

## Resources

- [Certora Tutorials](https://docs.certora.com/en/latest/docs/user-guide/tutorials.html): official Certora documentation and guided tutorials
- AlexZoid [personal site](https://alexzoid.com): write-ups on verifying real protocols
- [Updraft Assembly & Formal Verification Course](https://updraft.cyfrin.io/courses/formal-verification): comprehensive video course covering assembly and formal verification from the ground up
- [Find Highs Using Certora Formal Verification](https://dacian.me/find-highs-before-external-auditors-using-certora-formal-verification): practical guide with a companion [repo](https://github.com/devdacian/solidity-fuzzing-comparison) of simplified examples based on real code and bugs from private audits
- [RareSkills Certora Book](https://rareskills.io/tutorials/certora-book): structured tutorial covering CVL syntax, patterns, and common pitfalls
