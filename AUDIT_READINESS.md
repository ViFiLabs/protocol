# ViFi Protocol: Audit Readiness

**Status**: Not ready for an audit. Facts checked against `main` at commit `6b954ae` on 2026-10-13. The protocol is ready when every High item in section 15 is closed, and every Medium and Low item is closed or waived in writing to the auditors.

**Keeping it current**: a PR that changes a claim in this document updates it in the same PR (see the Audit readiness section of `AGENTS.md`). The measured figures (sections 3 and 4, the `MetaVifi` size in section 5, the tool results in section 12) describe the commit above. They are re-measured only when that commit is re-pinned.

It follows the [Cyfrin audit readiness list](https://github.com/Cyfrin/security-and-auditing-full-course-s23?tab=readme-ov-file#audit-readiness): the [Simple Security Checklist](https://github.com/nascentxyz/simple-security-toolkit/blob/main/audit-readiness-checklist.md) and [The Rekt Test](https://blog.trailofbits.com/2023/08/14/can-you-pass-the-rekt-test/). It supersedes the old-design document in vfe-internal-dev-docs.

## 1. Basic Info

| Field | Value |
|-------|-------|
| Protocol | ViFi (Virtual Finance) |
| Website, repository | https://vifilabs.xyz, https://github.com/ViFiLabs/protocol |
| Key contacts | https://x.com/varounsvlogs and https://x.com/tonyolendo |
| Documentation | [protocol_design_docs](https://github.com/ViFiLabs/protocol_design_docs) (specs, [core-maths](https://github.com/ViFiLabs/protocol_design_docs/blob/main/research/mathdocs/core-maths.md)), the [docs/](./docs) folder, and the READMEs: [README.md](./README.md), [script/README.md](./script/README.md) |

## 2. About the Project

ViFi brings emerging-market currencies on-chain (ARS, BRL, COP, KES, NGN, TTD in `config/`).
Each currency lives in one Virtual Fiat Environment (VFE). All VFEs sit in one custody contract, `MetaVifi`, on Uniswap v4.

- **Swaps:** a user swaps USDC for a currency's fiat-tracking token (FT) and back (`expansion`, `contraction`). On expansion the core mints FT and a reserve leg (RT), sells the RT for more FT in the vpAMM, and pays the user.
- **Guarantors** add FT and the Issuer's real-world fiat token (rwaFiat) to the ssAMM, a v4 custom curve, and earn rent.
- **Float and yield:** the vault `vifiUSDC` supplies the USDC float. Idle USDC earns in AYC venues (a Morpho USDC vault, sUSDS through Sky's PSM3).
- **Oracle:** Reclaim ZK proofs bring each rate on-chain. `OracleGate` judges them.
- **Termination:** a currency can be terminated and settled exactly. The protocol is not a fork. It rents audited parts and has no cross-chain messaging.

## 3. Stats

| Metric | Value |
|--------|-------|
| nSLOC | **4,480** in the 49 in-scope files (4,389 in the 38 files without interfaces) |
| Complexity score | **3,878** (3,688 without interfaces) |
| Method | `solidity-code-metrics` 0.0.28 on a copy of `src/` without `src/mocks/`, the scope in section 5. `script/` is out of scope and not counted. 14,339 lines, 8,163 of them comments. Largest: `MetaVifi` 767, `VifiUSDC` 479. |
| Security review timeline | Not set. See section 11. |

## 4. Setup and Tests

| Item | State |
|------|-------|
| Toolchain | Foundry `v1.8.1` (the CI pin), git submodules, Python 3 with `mpmath==1.3.0` (differential tests), `RPC_BASE` (archive Base mainnet URL for fork tests) and `RPC_BASE_SEPOLIA` (Base Sepolia URL, CI uses `https://sepolia.base.org`). The `DeployGenesis`, `CurrencyAdmission` and `Sepolia` suites read `RPC_BASE_SEPOLIA` in `setUp`, so they fail without it. They fork the chain head with no block pin, so they need no archive node and their results can change with the chain. Commands: [README.md](./README.md) (build, test) and [script/README.md](./script/README.md) (deploy). |
| Tests | 1,132 `test*` functions, 41 of them fuzzed. Fuzz runs: 1,000 default, 10,000 on PR, 25,000 on merge, all on one fixed seed, and 100,000 nightly on a fresh seed per night. A few fork-heavy tests carry lower per-profile caps. 8 invariant tests in 3 suites. 11 Python differential models. Fork tests pin a Base block. Committed gas and size snapshots fail CI on drift (this also gates EIP-170). |
| Last full run | 2026-10-13, `6b954ae`: 1,149 tests in 78 suites. All passed, none skipped. |
| Coverage | **99.1% lines** (2617 of 2640), 97.8% statements, **87.7% branches** (465 of 530), 98.7% functions (`make coverage` recipe, `src/` without mocks). Lowest branch coverage: `VifiUSDCStorage` 33%, `CoreLib` 40%, `TerminationLib` 50%. The Makefile and `buildspecs/coverage.yml` both enforce a 95% line floor over `src/` without `src/mocks/`. |

## 5. Security Review Scope

**Commit:** `6b954aeb69188956c67f37e6ce92f23b74886181`, the latest `main` on 2026-10-13. The team re-pins it at code freeze.

| Path | Scope | Note |
|------|-------|------|
| `src/` except `src/mocks/` | IN | `MetaVifi`, `VifiKeeper`, `ViFiFactory`, `VifiGovernance`, `ViFiLens`, ten libraries in `lib/`, `math/`, `hooks/`, `ayc/`, `oracle/`, `vault/`, `tokens/`, `utils/`, `interfaces/` |
| `script/`, `src/mocks/`, `test/` | OUT | The team keeps the deploy scripts out of scope by decision (issue #313). PR #304 hardened them, and the Base Sepolia suites rehearse the real deploy library. Mocks are testnet code. |
| `lib/` | OUT | Vendored: v4-core, v4-periphery, OpenZeppelin, uniswap-hooks, spark-psm, erc20-helpers. `reclaim-contracts` is a 7-file copy committed here. `openzeppelin-contracts-upgradeable` stays for planned hook upgradeability. No file imports it today. |

| Parameter | Value |
|-----------|-------|
| Chains | Base mainnet (8453) is the target ([script/README.md](./script/README.md)). Base Sepolia (84532) has a rehearsal deployment: [deployments/84532.md](./deployments/84532.md). Other chains are refused (`UnsupportedChain`). |
| Upgradeability, libraries | None today: no proxy. The team may add upgradeability to the hooks. Seven libraries are reached by DELEGATECALL: `AycLib`, `AirlockLib`, `WaterfallLib`, `TerminationLib`, `OtcLib`, `GuarantorLib`, `VARQLib` (`Deploy.checkLibraryLinks`). |
| Tokens | USDC (6 decimals) is the only asset in the vault and the AYC venues. Each currency also has one Issuer-supplied rwaFiat ERC-20 (section 7). FT and RT are 18-decimal ERC-20. vifiUSDC is ERC-4626 with ERC-2612. The core owns its vpAMM position in the PoolManager directly (salt 0, `AirlockLib`), not as an NFT. The ssAMM has no v4 position: its hook keeps an internal reserve ledger and a `shares` row for each Guarantor. Core maths uses 18 decimals and rounds in favour of the protocol. |
| Compiler, size | Solc `0.8.30` (v4-core pins `0.8.26`), EVM `cancun`, `via_ir`, optimizer runs 200. `MetaVifi` runtime is 24,537 B of 24,576 B: 39 B spare, and the test harness has 4 B, so a fix that adds code can break deployability. |

## 6. Actors & Roles

Access control is OpenZeppelin `AccessManager`, wired by `VifiGovernance` (see its header). The Admin and the Curator are multisigs (Safes). On testnet every role is a Safe. The mainnet Safes do not exist yet. The team creates them and sets the delays before the mainnet deploy (issue #307), and the audit uses the testnet structure.

| Actor | Doors | Delay |
|-------|-------|-------|
| **Admin** | Role table, target closure, one-shot pointer doors. Appoints the Owner and the Guardian. | None |
| **Owner** | Appoints the Curator and the Allocator. Sets vifiUSDC fees. Collects the manager purse. | None |
| **Curator** | Lists and delists AYC venues, steps their exposure caps inside the ramp, sets OTC floors, creates currencies (names the Issuer), sets vault epoch timing. | The Curator execution delay, then the Guardian can cancel. Base Sepolia sets it to 0. No mainnet value yet: the team sets it before the mainnet deploy (issue #307). |
| **Curator**, termination | `declareTermination`, after the Guardian co-signs. | None. `VifiKeeper` checks Curator membership and skips the delay. |
| **Allocator** | `pushToHub`, `pullFromHub`, `deployIdle`, `deployHubToHeadroom`, `setOtcPremiumLimit`, `addDepth`, `removeDepth`. | None |
| **Guardian** | `pause`, `cosignTermination`. Cancels scheduled Curator and Allocator operations. | None |
| **Anyone** | `expansion`, `contraction`, `markYield`, `realizeForLoss`, `enforceTermination`, `convertExcessHeadroom`, `publishRate` (with a Reclaim proof), Guarantor liquidity, vifiUSDC deposits and redemptions. | n/a |
| **Issuer** | Named by the Curator. Funds the genesis USDC stake (10% of the provision) and the rwaFiat seed. Consents with one Permit2 batch signature. | n/a |

`pause(isGlobal, ccy, duration)` is Guardian only. It stops the core or one currency. The duration is capped by the immutable `pauseMax()` (canon: 7 days). It ends by itself. There is no `unpause`.

## 7. Protocol Risks

| Risk | Auditors evaluate? | Notes |
|------|--------------------|-------|
| Centralization | Accepted for v1 | The Admin and the Curator are multisigs. V1 stays carefully centralized behind multisig access. V2 aims to decentralize step by step with governance token holders. |
| Rogue admin takes user funds | Accepted for v1 | Same reason. The Admin can remap any door instantly. The Owner cannot touch the core except the purse. |
| Odd tokens (fee-on-transfer, rebasing, pausable, blacklist) | Yes, for rwaFiat | USDC, Morpho shares and sUSDS are known. Each currency adds an rwaFiat token that the Curator chooses. See the rwaFiat assumptions below. |
| External pause or blacklist | Yes | USDC can pause or blacklist. A venue can limit withdrawals. |
| Oracle | Yes | Reclaim proofs. The gate applies a band, a move budget and staleness limits. |
| External venue | Yes | A venue can misreport, go silent or fail to pay (issue #115). |
| EIP compliance | Yes | ERC-4626, ERC-7540 and ERC-2612 on vifiUSDC. |

**rwaFiat tokens.** The Curator names the rwaFiat token of each currency in `createCurrency` (`ViFiFactory.CurrencyParams`). On Base mainnet the repo sets one: cNGN, 6 decimals (`Addresses.sol`, `config/ngn.config.toml`). The other currencies have Base Sepolia mocks only.
`VifiKeeper` moves the token with `safeTransferFrom`, and the ssAMM books the amount it asks for (`ssAMMHook._getAmountIn`). No code compares balances before and after. `test/RwaFiat.t.sol` and two ssAMM ledger tests in `test/ssAMMLiquidity.t.sol` check cNGN against the rules below on the pinned Base fork. The same file runs a fee-on-transfer mock and a rebasing mock through the real keeper and PoolManager path. With a fee, the genesis seed and a later deposit revert, because the core receives less than it must pay. After a negative rebase, custody is under the ledger and the exit that needs the missing fiat reverts, and those exits stay blocked. In both cases the book pays out no fiat that it does not hold. The code assumes that each admitted rwaFiat:
- delivers the full amount on every transfer (no fee, no burn)
- does not rebase
- reports a fixed `decimals()` of 18 or less (`UnsupportedDecimals` refuses more)

The code does not enforce these rules on-chain. A pause or blacklist by the rwaFiat issuer can block the deposits and payouts of that token.

cNGN meets the three rules at Base block 50,753,601: a transfer and a `transferFrom` deliver the full amount and leave the supply unchanged, a year and a million blocks change no balance, and `decimals()` is 6. cNGN is an ERC-1967 proxy. Its implementation is `0x941360b66CcB94012e85225639476B43999C6cf3`, and its proxy admin `0x639e6756f129B3bb67961488E10daD3A3380aF83` can replace the logic, so the result holds for that implementation only. The implementation has a `pause()` function, and the token is not paused at that block. The Curator checks every later rwaFiat token before naming it: see "Adding a currency" in [script/README.md](./script/README.md).

## 8. Known Issues

Open GitHub issues on this repository are known issues: https://github.com/ViFiLabs/protocol/issues

The code also has these caveats (`VifiGovernance.sol` header, venue adapters):
- Nothing checks that the Admin or Owner is a contract. Both act with no delay, and the Guardian cannot cancel them. The Admin can remap any door instantly.
- The effective Curator timelock is at most the grant delay. Grant delays read zero for the first five days.
- The Morpho Vaults V2 venue reports `maxWithdraw` as 0 while `withdraw` works. A contraction, `drawFloat` or claim can revert with `VenueCannotPay`. A contraction can also revert with `FrictionExceedsFloat`.
- The last vault claim can pay up to 10 raw USDC units less than `maxRedeem` reports. This happens when the venue rounds against the vault and no free float is left to absorb it. A claim that loses more than 10 units reverts with `ClaimFrictionTooHigh` (issue #333).
- `navL()` and the buffer floor read vpAMM spot marks. A routed swap moves them.
- The exposure-cap ramp reads live AUM, which includes venue valuations. A donation, or a deposit in the same transaction as the step, lifts the ramp bounds by their share of it. A raised cap still needs the Allocator to deploy into it.
- The ramp checks the 40% ceiling only when a cap is written. If AUM falls later, a stored cap can exceed 40% of AUM, and the Allocator can still deploy up to it. A Curator cut waits the Curator delay; the immediate brake is the Guardian's global pause, which stops `deployIdle`.
- `OracleGate` measures freshness from the signed claim time, not from the time the source observed the rate. If the source stalls, new proofs stay fresh and the `tau_stale` fallback does not start. Accepted for the audit (issue #351, Low: it needs the official source to fail without notice).
- The mainnet role holders and delays are not set (issue #307). The team creates the Safes and sets the delays before the mainnet deploy, not before the audit.
- The team reviewed the reentrancy and CEI paths of the direct doors and found no exploitable bug (issue #56). The review is the plan on the branch `docs/reentrancy-cei-plan`. It is not merged into `main`, and it reads the code at `bc3fd31`. It ranks every external-call site, and it tests two paths with a hostile rwaFiat token. This is not a guarantee that there are no reentrancy bugs. The plan lists the hostile-token tests that are still to write.
- The team waives the stateful invariant suite over the core's money flows until after the audit (issue #341). The auditors should treat it as not done.
- A step to zero from a nonzero cap closes a venue for good. A venue listed at zero is open. It books losses and no gain, and no later step raises its cap. Its real yield reaches idle USDC through `fund` and is never booked as yield. It returns only by emptying, delisting and listing again.

## 9. Invariants

The code uses no invariant numbers. This list comes from [core-maths section 2](https://github.com/ViFiLabs/protocol_design_docs/blob/main/research/mathdocs/core-maths.md) and
[overview tech spec section 8](https://github.com/ViFiLabs/protocol_design_docs/blob/main/tech-spec/overview-tech-spec.md#8-invariant-enforcement-the-v1-post-hook-universalized) (I1 to I10).
The spec asks for one close-assert on all ten. `MetaVifi` has none. It runs per-call checks (issue #81, closed).
A search of `src/` finds no runtime check for I1, I2, I5 and I7.

The formulas are in core-maths. This table says what each invariant protects.

| ID | What it protects | On main |
|----|------------------|---------|
| I1 | Escrow: every dollar the VFE answers for sits in exactly one bucket. | Computed as the sum of the buckets (`ViFiLens`). Summed in `test/BackingBound.sol`. |
| I2 | Fiat supply: no currency circulates unaccounted. | The circulating supply is derived from `ft.totalSupply()`. |
| I3 | R location: all redemption tokens (R) sit in the pool or the parked book. Users hold none. | `CoreLib.assertLocations` reverts `RLocationInvariantViolated`. `test/RLocationInvariant.t.sol`. |
| I4 | Headroom: the USD supply never falls below the R supply. | `CoreLib` reverts `HeadroomNegative` when it computes the headroom. |
| I5 | Coverage: the R supply equals the value of everything that backs it (theorem, Prop 1). | Follows from I2 and I3. No runtime check. |
| I6 | Removal bound: the pool keeps enough R to serve an exit of the whole circulating supply. | `AirlockLib` reverts `RemovalExceedsResidual`. |
| I7 | Backing: the USD that the vault answers for never exceeds the value of its USDC and AYC. | Tests only (`Ayc.t.sol`, `Impairment.t.sol`). Runtime ruling: issue #184. |
| I8 | ssAMM reserves are owned by the Guarantor shares. | By construction at the hook. `test/ssAMMInvariant.t.sol`. |
| I9, I10 | Wrapper sum, proxy mirror. | Retired (FT is a real ERC-20). |

Also in core-maths section 2: the vpAMM keeps its constant product (Uniswap v4 pool math; `test/vpAMMHookInvariant.t.sol`) and the escrow balance (theorem, Prop 8).
The code adds three checks. `FLocationInvariantViolated`: the core holds at least the parked fiat, `Z_F`, in FT. `OtcFiatLocationInvariantViolated`: OTC fills keep the FT supply. `UnderPaid`: the payer's token arrives in full.

The design docs (`mechanism-mechanics/`) name more structural invariants. This document does not check how `main` enforces each. Ledger: no user-held R, no rwaFiat term in `M_U`, the oracle cannot move the ledger, seniority is Vault then Beta then Fiat. Pricing: contraction never reprices (Prop 5), no naked burn of `Z_R`. Vault: share operations are price-invariant (Prop 10), NAV is never cached, vifiUSDC redeems from `A_U` only. Governance: zero-delta closure, bounded discretion, the pause expires by itself.

The vault has five `onlyVault` doors. Only `putFloat` (USDC in) and `drawFloat` (USDC out) move tokens. `reserveFloat`, `releaseFloat` and `accrueManagerFee` only change ledger buckets (`aResU`, `aU`, `tU`), so the access invariant holds for them.

## 10. External Dependencies

| Dependency | Use | Risk | Notes |
|------------|-----|------|-------|
| Uniswap v4, OpenZeppelin, `uniswap-hooks` | Pools, swaps, positions, `AccessManager`, `ERC4626`, hooks | Medium | Addresses in `src/utils/Addresses.sol`. Vendored submodules. |
| Reclaim Protocol | ZK proofs for oracle rates | High | Witness network trust. `OracleZk` checks origin. `OracleGate` applies policy. |
| Morpho Vaults V2 (Steakhouse Prime USDC) | Default AYC venue | Medium | Liquidity limit is unobservable. |
| Sky PSM3 and sUSDS | Second AYC venue | Medium | Finite inventory. Can refuse large deposits. |
| Circle USDC | The asset of the vault and the AYC venues | Medium | Can pause or blacklist. |
| rwaFiat tokens (cNGN on Base mainnet) | The counter leg of each ssAMM | Medium | Chosen by the Curator. Rules in section 7. |

## 11. Previous Audits and Resources

ZerodriftSec did one paid external audit (below). The team runs PR reviews routinely.

ZerodriftSec did a paid audit of the code, with AI only. It raised potential areas of concern, and two became valid issues, filed on 2026-10-24: issue #350 and issue #351. PR #355 fixed issue #350. Issue #351 is Low and accepted for the audit (section 8). The Cyfrin audit is the team's first audit by human auditors. The team plans no other outside review before it (issue #314).
Resources: [protocol_design_docs](https://github.com/ViFiLabs/protocol_design_docs), [docs/](./docs), [deployments/84532.md](./deployments/84532.md). There are no explainers besides the design docs.

## 12. Simple Security Checklist

| Check | State |
|-------|-------|
| Latest Solidity, libraries, tests, fuzz | Solc `0.8.30`. OpenZeppelin and Uniswap v4. Tests, fuzz and invariants: section 4. |
| Static analysis (Slither) | Run once, on 2026-10-19 at `5707ca6`: 121 results over `src/` without mocks. Each is accepted, tracked by an issue, or a follow-up in issue #322. See [docs/slither-triage.md](./docs/slither-triage.md). It is not a CI gate. Re-run it on the audit commit. |
| Other automated checks | `forge fmt --check`, event-surface and layout checks, size and gas snapshot gates, and a `forge lint` step that cannot fail (see below). |
| NatSpec | The core, lens, vault, governance, oracle and AYC have interfaces with NatSpec. `VifiKeeper`, `ViFiFactory` and the hooks have none (issue #221). A scan flags 20 of 249 external and public functions with no NatSpec. Eight need it: the six external `AycLib` functions and `SplitLeg.mint` and `burn`. |
| Compiler warnings | 11: two in `src/`, four in `script/` (out of scope), five in vendored code (below). |
| Assembly, `unchecked`, `public` | One memory-safe assembly block (`OracleZk.sol` line 124). No `unchecked`. Seven public non-view functions: six override inherited ones, and `VifiUSDC.rollOpenEpoch` is called internally. |
| CEI and reentrancy review of the direct doors | Done as a plan on the branch `docs/reentrancy-cei-plan` (issue #56, section 8). It found no exploitable bug, and it is not a guarantee. Two paths are tested with a hostile rwaFiat token. The FREI-PI pattern is a rule in `AGENTS.md`. |
| Deploy scripts, areas of uncertainty | Deploy scripts are out of scope by decision (section 5, issue #313). The checklist lists them as bare minimum, so the team tells the auditors in writing that this is an exception. The team names no areas of uncertainty. |
| Spellcheck, outside sanity check | `codespell` finds no typo in `src/`, `docs/` and the READMEs (`.codespellrc` lists the identifiers and British spellings it skips). It is not a CI step. ZerodriftSec did a paid audit, and Cyfrin is next (section 11). |

Tool results on 2026-10-13 at `6b954ae` (Foundry `1.8.1`). Re-run them on the audit commit.

| Tool | Result |
|------|--------|
| `forge build --force --skip 'test/**' --sizes` | Passes in 65 s with 11 solc warnings. In `src/`: `math/ssAMMMath.sol:28` (shadowing) and `lib/WaterfallLib.sol:378` (can be `view`). In `script/helpers/Deploy.sol` (out of scope): lines 439, 726, 901, 1138. Five are in vendored code. |
| `forge lint --only-lint=unsafe-typecast src` (the CI step) | 4 warnings, exit code 0: `uint64(block.timestamp)` at `VifiUSDC.sol:271`, `:492` and `VifiUSDCStorage.sol:208`, `:213`. The step passes no `--deny`, so it never fails. |
| Forge's built-in lint during the build | `src/`: 163 warnings and 230 notes. The largest groups: `unused-return`, `require-revert-in-loop`, `block-timestamp`, `reentrancy-events`. `forge fmt --check` and the event-surface and layout checks pass. |

## 13. The Rekt Test

| # | Question | Answer |
|---|----------|--------|
| 1 | Actors, roles and privileges documented? | **Yes.** Section 6. |
| 2 | External services, contracts and oracles documented? | **Yes.** Section 10. |
| 3 | A written and tested incident response plan? | **No.** The Guardian pause exists and `test/Pause.t.sol` covers it. There is no runbook. |
| 4 | The best ways to attack the system documented? | **Partly.** The design docs record attack paths. There is no single threat model. |
| 5 | Identity and background checks on employees? | **Yes.** |
| 6 | A team member with security in their role? | **Yes.** 0xumarkhatab. |
| 7 | Hardware security keys for production systems? | **No.** The testnet uses a multisig setup. The team will replicate it on mainnet. |
| 8 | Key management needs multiple humans and physical steps? | **Partly.** The testnet roles are multisigs (Safes). No mainnet deployment exists yet. |
| 9 | Key invariants defined and tested on every commit? | **Yes.** Section 9. The PR gate runs the `pr` profile. |
| 10 | The best automated tools used? | **Partly.** Fuzz, invariant, differential and fork tests run in CI. Slither ran once and is not a CI gate. |
| 11 | External audits and a bug bounty? | **Partly.** One paid audit (ZerodriftSec). No bug bounty yet. |
| 12 | Avenues for abusing users considered? | **Partly.** Section 8. |

## 14. Post-Deployment Planning

| Question | Answer |
|----------|--------|
| Bug bounty, monitoring | No bug bounty (the protocol is pre-launch). Monitoring is not configured. |
| Suggested monitoring targets | `OracleGate.isStale`, pause events, scheduled and executed Curator operations, role grants, `AdapterUnreadable` and `AdapterCapStepped` events, `VenueCannotPay` and `FrictionExceedsFloat` reverts, termination declarations |
| Incident response team | The protocol team. |

## 15. Open Items Before the Audit

Each row links the issue that tracks it. The PR that closes the issue removes the row.

| Priority | Item | Issue |
|----------|------|-------|
| High | Re-pin the audit commit at code freeze (section 5) | issue #305 |
| Medium | Merge the reentrancy and CEI plan from the branch `docs/reentrancy-cei-plan`, and write the hostile-token tests that it lists as still to do | issue #56 |
| Before mainnet deploy | Create the mainnet Safes and set the role holders and delays: the Admin, the Owner, the Curator delay and the grant delay (section 6) | issue #307 |
| Medium | Fix the two compiler warnings in `src/`. Make the `forge lint` CI step able to fail: fix the four casts, then pass `--deny warnings` (section 12) | issue #309 |
| Medium | Add NatSpec to the eight functions (section 12), and decide on interfaces for `VifiKeeper` and `ViFiFactory` | issue #311, issue #221 |
| Low | Act on the Slither findings that need a change to `src/` (section 12) | issue #322 |
