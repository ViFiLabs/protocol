# Formal Verification Report: ViFi (Public Summary)

- Date: December 7th, 2026
- Audit Repo: https://github.com/Cyfrin/audit-2026-10-vifi
- Client Repo: https://github.com/ViFiLabs/protocol ([47de00c2](https://github.com/ViFiLabs/protocol/tree/47de00c20c0dd0d2edfaeb6c97486f93c03e00c9/src))
- Mitigation Commit: [36cde5ab](https://github.com/ViFiLabs/protocol/tree/36cde5ab050a03ce7069445e21ea63be1a0298a7)
- Author: [AlexZoid](https://x.com/alexzoid) ([Cyfrin](https://x.com/cyfrin) private formal verification engagement)
- Certora Prover version: 8.19.2

---

## Table of Contents

1. [About This Document](#about-this-document)
2. [Verification Scope](#verification-scope)
3. [Methodology](#methodology)
   - [Setup Scenes](#setup-scenes)
   - [Types of Properties](#types-of-properties)
   - [Types of Assumptions](#types-of-assumptions)
4. [Results](#results)
5. [Full Report](#full-report)

---

## About This Document

This document is a public summary of the formal verification of ViFi. It records the code revisions verified, the contracts in scope, the method, and the number and final status of the properties.

The statements of the individual properties, the verification setup of each contract and the technical details behind the results are omitted from this public summary to limit disclosure of security-sensitive information. The complete report was delivered privately, together with the verification suite. Recipients of the full report can use the SHA-512 hash in the last section to confirm that their copy matches the report this summary refers to.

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

---

## Methodology

Certora Formal Verification (FV) provides mathematical proofs of smart contract correctness by verifying code against a formal specification. Unlike testing and fuzzing which examine specific execution paths, Certora FV examines all possible states and execution paths.

The process involves crafting properties in CVL (Certora Verification Language) and submitting them alongside compiled Solidity smart contracts to the prover. The prover transforms the contract bytecode and rules into a mathematical model and determines the validity of rules.

### Setup Scenes

A scene is the set of contracts the prover compiles for one verification run. Each is present as **real** bytecode or as a model: a **CVL model**, a stand-in written in the specification language, or a small **Solidity model** where the neighbour must call back into the target or the target catches its revert; every target is real in the scene that verifies it (two source files run as patched copies).

A scene splits into a setup and the rules that run over it. The setup links the compiled contracts, sends each outgoing call to a model, a compiled neighbour or out of scope, or leaves it unresolved, and the prover then answers it with any value, and rewrites in CVL the internal functions the prover cannot analyse.

A **solo** scene compiles one target and models every neighbour; it carries whatever valid state that target's storage admits, and every property that needs no second contract.

A **joint** scene compiles several contracts and links them, is named `A_LinkedB`, and executes the seam between them rather than modelling it. Where the core is one of them, parts of two of its libraries are CVL models.

The setup also narrows: one symbolic currency id where the scene has that dimension, two for isolation rules, bounded sets where a property sums (token holders, currencies, yield venues), every loop unrolled to a fixed count. The full report lists each scene's own bounds.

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

---

## Results

Every verdict comes from the Certora Prover, the version named in the header. A property is every invariant and rule the suite states.

| Mark | Meaning |
|---|---|
| <img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> | **Proved**: verified by the prover on the fixed code, as written or in its restated form; one property is proved by one run at an input point the rule pins |
| <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> | **Reserved**: this summary gives no result for the property. Either it is not decided on the fixed code within this engagement, or its result is given only in the full report. |

| Contract | Properties | <img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Proved | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Reserved |
|---|---|---|---|
| MetaVifi | 673 | 284 | 389 |
| ERC4626Adapter | 43 | 35 | 8 |
| SusdsAdapter | 48 | 45 | 3 |
| OracleGate | 149 | 124 | 25 |
| OracleGate_LinkedOracleZk | 45 | 37 | 8 |
| OracleZk | 46 | 39 | 7 |
| ssAMMHook | 156 | 96 | 60 |
| MetaVifi_LinkedssAMMHook | 69 | 14 | 55 |
| VifiUSDC | 306 | 276 | 30 |
| ViFiFactory | 16 | 7 | 9 |
| VifiGovernance | 21 | 19 | 2 |
| SplitLeg | 24 | 23 | 1 |
| **Total** | **1596** | **999** | **597** |

| Type of property | Properties | <img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Proved | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Reserved |
|---|---|---|---|
| Valid State | 266 | 123 | 143 |
| Variable Transitions | 127 | 69 | 58 |
| State Transitions | 44 | 27 | 17 |
| High Level | 184 | 111 | 73 |
| Unit Tests | 353 | 219 | 134 |
| ERC4626 | 25 | 25 | 0 |
| Reachability | 250 | 160 | 90 |
| Reverts | 298 | 238 | 60 |
| Access Control | 49 | 27 | 22 |
| **Total** | **1596** | **999** | **597** |

Of the 1596 properties, 999 are proved on the fixed code. The other 597 are reserved: this summary gives no result for them and makes no claim about the fixed code from them either way. 134 of the reserved properties reached the prover's time limit before a result.

Of the 999 properties proved on the fixed code, 141 assume a valid-state invariant not yet proved there (104 invariants).

---

## Full Report

The full report, `VIFI-FV.pdf`, gives every property with its statement and status, the verification setup of each contract and the steps to reproduce the results. It was delivered privately. Its SHA-512 hash is:

```
4570279f8d72ef5c50d6b7ca0d806480229cf1c74a57f249147e873bfed38f1a01b3bf264d2db5dcd5b8f3780fb2b13fd94a552f6d4670d9d2f880f1f0645334  VIFI-FV.pdf
```

To check a copy, run `sha512sum VIFI-FV.pdf` on Linux or `shasum -a 512 VIFI-FV.pdf` on macOS and compare the result with the hash above.
