# Formal Verification Report: ViFi (Public Summary)

- Date: December 29th, 2026
- Audit Repo: https://github.com/Cyfrin/audit-2026-10-vifi
- Client Repo: https://github.com/ViFiLabs/protocol ([09b858ed](https://github.com/ViFiLabs/protocol/tree/09b858edc8e5dd7c693dd7c2765b791d2a1e9a81/src) plus one later commit, named in the full report)
- Author: [AlexZoid](https://x.com/alexzoid) ([Cyfrin](https://x.com/cyfrin) private formal verification engagement)
- Certora Prover version: 8.21.0 and 8.22.0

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

This document is a public summary of the formal verification of ViFi. It records the code revision verified, the contracts in scope, the method, and the number and final status of the properties.

The statements of the individual properties, the verification setup of each contract and the technical details behind the results are omitted from this public summary to limit disclosure of security-sensitive information. The complete report was delivered privately, together with the verification suite. Recipients of the full report can use the SHA-512 hash in the last section to confirm that their copy matches the report this summary refers to.

---

## Verification Scope

**The core and its entry points**

1. **MetaVifi**: the core, which holds the USDC float and every ledger, mints and burns FT and RT, and runs marks, losses, terminations and claims.

2. **SplitLeg**: the ERC-20 code of each currency's fiat-tracking token (FT) and redemption token (RT), which only the core mints and burns.

3. **VifiKeeper**: the entry contract, which opens Uniswap v4 locks for the core's calls and makes its caller the owner of each Guarantor position.

4. **ViFiLens**: the read-only views of the core's state.

**The liquidity providers' vault**

5. **VifiUSDC**: the liquidity providers' vault share: ERC-4626 deposits at live NAV, ERC-7540 redemptions by epoch, its USDC in the core.

**The pools' hooks**

6. **VARQHook**: the v4 hook of each USDC/FT pool, which turns every swap into the core's expansion or contraction and keeps nothing.

7. **vpAMMHook**: the v4 hook of each FT/RT pool: only the core swaps or adds liquidity, only its factory opens a pool; it refuses donations and swaps under a protocol fee.

8. **ssAMMHook**: the StableSwap hook of each FT/rwaFiat pool, which keeps the Guarantors' reserves, shares and rent, pays exits after the lock and escrows refused legs.

**The rate**

9. **OracleGate**: the rate judge, which accepts a proven print only within its age, range, deviation band and move budget, and serves the rate to the core.

10. **OracleZk**: the proof store, which verifies a Reclaim proof, records a print newer than the last accepted one and hands it to the gate.

11. **ReclaimProofUtils**: the proof reader, which extracts a proof's JSON fields, checks URL prefixes and parses the decimal rate and the date.

**The yield venues**

12. **ERC4626Adapter**: the yield venue adapter for an ERC-4626 vault (Steakhouse Prime USDC by default), valued in USDC under the core's gain ceiling.

13. **SusdsAdapter**: the yield venue adapter for Sky's sUSDS, swapped through Spark PSM3 within par bounds and valued under the same ceiling.

**Creation and access**

14. **ViFiFactory**: the contract that creates a currency: it checks the parameters and hooks, opens the pools, registers it with the core and reports the genesis seed.

15. **VifiGovernance**: the access manager: OpenZeppelin's AccessManager with five roles, three one-time binders, a Curator check and an execution window.

---

## Methodology

Certora Formal Verification (FV) proves properties of a contract over all its possible states and execution paths, where testing and fuzzing examine specific ones.

The properties are written in CVL (Certora Verification Language); the prover turns them and the compiled contracts into a mathematical model and decides each rule.

### Setup Scenes

Each contract is verified over its **real** bytecode and stands in as a **CVL model** inside another contract's scene.

A variant scene changes one layer: a library or a heavy function that the main scene models runs as code there.

Each contract's **valid state** is a set of invariants checked over its scene, which the scene's other rules assume through `requireInvariant`.

A joint scene, named `A_LinkedB`, runs the real bytecode of both contracts. Some of the core's heavy library functions stay models there.

### Types of Properties

Properties follow the categories of the [official Certora methodology](https://github.com/Certora/Tutorials/blob/master/06.Lesson_ThinkingProperties/Categorizing_Properties.pdf), extended with Reverts, ERC4626, Reachability, Access Control and Soundness. A **parametric** category is checked against every external function of the scene; the rest name the call they are about.

**Valid State** (parametric): invariants that hold in every reachable state; other properties take them as preconditions.

**State Transitions** (parametric): how a valid state may change, and in what order.

**Reverts**: exactly when a call must fail and when it must not:

- Revert rules: a call that breaks a condition always fails.
- Liveness rules: a call that meets every condition never fails.

**Variable Transitions** (parametric): one storage variable at a time: any external call moves it only as its own law allows, or not at all.

**High Level**: the whole effect of one function or of several calls: what must change, what must not, and what a later call reverses.

**ERC4626**: the vault share's EIP-4626 conformance where ViFi follows it.

**Reachability**: `satisfy()` witnesses that a workflow executes and takes effect in its scene's setup. A witness may sit at a value the code refuses, or at books no run of the code produces.

**Access Control** (parametric): for each piece of state, the callers that may move it.

**Soundness**: a simplified stand-in (summary) of the scenes is checked against the real code on its own harness.

### Types of Assumptions

**SAFE**: excludes no reachable state: it follows from the code or the EVM, or holds in any realistic deployment (distinct pool keys hash to distinct ids).

**UNSAFE**: cuts paths this scene does not cover, for tractability, a tool limit or a fact only another scene proves (at most two currencies).

**TRUSTED**: excludes only what a trusted party or contract outside the scene prevents (the fee and gamma bounds the factory checks).

**PROVED**: not an assumption: a fact with a rule or invariant of its own; a property resting on it counts as Proved only once that one is proved.

**ASSERT**: used in models: a `require` where the real code reverts, which drops that path instead of reverting (`InsufficientBalance` in the token model).

---

## Results

Every verdict comes from the Certora Prover, one of the versions named in the header. A property is every invariant and rule the suite states.

| Mark | Meaning |
|---|---|
| <img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> | **Proved**: verified by the prover on the fixed code, as written or in its restated form |
| <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> | **Reserved**: this summary gives no result for the property. Either it is not decided on the fixed code within this engagement, or its result is given only in the full report. |

| Contract | Properties | <img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Proved | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Reserved |
|---|---|---|---|
| SplitLeg | 35 | 35 | 0 |
| MetaVifi | 911 | 504 | 407 |
| MetaVifi_LinkedssAMMHook | 82 | 58 | 24 |
| ViFiLens_LinkedMetaVifi | 4 | 0 | 4 |
| VifiKeeper | 130 | 111 | 19 |
| VifiUSDC | 337 | 289 | 48 |
| VifiUSDC_LinkedMetaVifi | 68 | 34 | 34 |
| VARQHook | 44 | 38 | 6 |
| VARQHook_LinkedMetaVifi | 42 | 9 | 33 |
| ssAMMHook | 170 | 145 | 25 |
| vpAMMHook | 29 | 24 | 5 |
| ReclaimProofUtils | 35 | 31 | 4 |
| OracleGate | 147 | 132 | 15 |
| OracleGate_LinkedOracleZk | 38 | 28 | 10 |
| OracleZk | 49 | 44 | 5 |
| ERC4626Adapter | 41 | 30 | 11 |
| SusdsAdapter | 52 | 46 | 6 |
| ViFiFactory | 17 | 14 | 3 |
| VifiGovernance | 26 | 22 | 4 |
| **Total** | **2257** | **1594** | **663** |

| Type of property | Properties | <img src="./assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> Proved | <img src="./assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16"> Reserved |
|---|---|---|---|
| Valid State | 286 | 174 | 112 |
| State Transitions | 40 | 40 | 0 |
| Reverts | 399 | 373 | 26 |
| Variable Transitions | 158 | 127 | 31 |
| High Level | 881 | 640 | 241 |
| ERC4626 | 33 | 32 | 1 |
| Reachability | 387 | 147 | 240 |
| Access Control | 72 | 60 | 12 |
| Soundness | 1 | 1 | 0 |
| **Total** | **2257** | **1594** | **663** |

Of the 2257 properties, 1594 are proved on the fixed code. The other 663 are reserved: this summary gives no result for them and makes no claim about the fixed code from them either way.

---

## Full Report

The full report, `VIFI-FV.pdf`, gives every property with its statement and status, the verification setup of each contract and the steps to reproduce the results. It was delivered privately. Its SHA-512 hash is:

```
9154dd3715860411bdb780891766c406b20e5a753dc4a9a463579b228f62f88c642dc22e785aa1829608566225f00e66f4f44b8aad02d87def972e18b9ca70db  VIFI-FV.pdf
```

To check a copy, run `sha512sum VIFI-FV.pdf` on Linux or `shasum -a 512 VIFI-FV.pdf` on macOS and compare the result with the hash above.
