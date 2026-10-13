# ViFi Protocol: Audit Readiness

**Status**: Draft for review. Part of issue #300. Facts checked against `main` at commit `6b954ae` on 2026-10-13.
Each `[TODO: ...]` marks an answer or an action that the team owns. Section 18 ranks the open items.

**Purpose**: One entry document for security reviewers. It follows the
[Cyfrin audit readiness list](https://github.com/Cyfrin/security-and-auditing-full-course-s23?tab=readme-ov-file#audit-readiness):
the [Simple Security Checklist](https://github.com/nascentxyz/simple-security-toolkit/blob/main/audit-readiness-checklist.md)
and [The Rekt Test](https://blog.trailofbits.com/2023/08/14/can-you-pass-the-rekt-test/).
It supersedes the old-design document in vfe-internal-dev-docs.

---

## 1. Basic Info

| Field | Value |
|-------|-------|
| Protocol name | ViFi (Virtual Finance) |
| Website | https://vifilabs.xyz `[TODO: TEAM INPUT, carried from the old document]` |
| Documentation | [protocol_design_docs](https://github.com/ViFiLabs/protocol_design_docs) (mechanism docs, maths, overview tech spec) and the `DESIGN*.md` files in this repository. `[TODO: TEAM INPUT, name the canonical spec at the audit commit. Some specs sit on feature branches of the docs repo, not on its main.]` |
| Maths | [core-maths](https://github.com/ViFiLabs/protocol_design_docs/blob/main/research/mathdocs/core-maths.md) |
| Key contact | `[TODO: TEAM INPUT]` |
| Repository | https://github.com/ViFiLabs/protocol |

---

## 2. About the Project

ViFi brings emerging-market currencies on-chain. Each currency lives in one Virtual Fiat
Environment (VFE). All VFEs sit inside one custody contract, `MetaVifi`.

- A user swaps USDC for a currency's fiat-tracking token (FT) and back, through Uniswap v4 pools. These two swaps are `expansion` and `contraction`.
- On expansion the core mints both legs of a split, the reserve leg (RT) and FT. It sells the RT in the vpAMM pool for more FT. It pays the user in FT.
- Guarantors add liquidity to the ssAMM, a Uniswap v4 custom curve that pairs FT with the Issuer's real-world fiat token (rwaFiat). They earn rent.
- The vault `vifiUSDC` supplies the USDC float. Idle USDC can earn yield in AYC venues (a Morpho USDC vault, sUSDS through Sky's PSM3).
- An oracle chain brings each currency's rate on-chain with Reclaim ZK proofs.
- A currency can be terminated and settled exactly. See [DESIGN-termination.md](./DESIGN-termination.md).

The current currencies are in `config/`: ARS, BRL, COP, KES, NGN, TTD.
For the full design read [DESIGN.md](./DESIGN.md) and the files it links.

---

## 3. Stats

First-party code in `src/`, counted as non-blank, non-comment lines (a script that strips comments, 2026-10-13, commit `6b954ae`). This is not the solidity-metrics nSLOC.

| Area | Lines |
|------|-------|
| `MetaVifi.sol` (core) | 863 |
| `VifiKeeper.sol`, `ViFiFactory.sol`, `VifiGovernance.sol`, `ViFiLens*.sol` | 590 |
| `lib/` (nine libraries) | 1694 |
| `math/` | 134 |
| `hooks/` (vpAMM, ssAMM, VARQ) | 515 |
| `ayc/` (venue adapters) | 144 |
| `oracle/` | 282 |
| `vault/` (vifiUSDC) | 620 |
| `tokens/`, `utils/` | 161 |
| **Total (no interfaces, no mocks)** | **5003** |

With the 200 code lines in `interfaces/` the total is 5,203. The files hold 14,388 physical lines, so
about two thirds of them are comments or blank lines (mostly NatSpec and design notes).

| Metric | Value |
|--------|-------|
| nSLOC | `[TODO: run solidity-metrics on the audit commit. The tool is not installed on the build machine.]` |
| Complexity score | `[TODO: run solidity-metrics]` |
| Security review timeline | `[TODO: TEAM INPUT]` |

---

## 4. Setup

### Requirements

- [Foundry](https://book.getfoundry.sh/getting-started/installation). CI pins `v1.8.1`.
- Git submodules: `git submodule update --init --recursive`.
- Python 3 with `mpmath==1.3.0`. The differential tests in `test/differential/` call it over FFI.
- `RPC_BASE`: an archive-capable Base mainnet RPC URL. The fork suites pin a historical block.

### Commands

```bash
make install     # git hooks
make build       # compile, with contract sizes
make test        # forge test --isolate
make test-pr     # the light CI gate (pr profile)
make test-ci     # the heavy CI gate (ci profile)
make coverage    # line coverage of src/, gated at COVERAGE_MIN
make snapshot    # re-record the gas and size snapshots
```

`[TODO: add a root README.md with the commands above. Main has none.]`

### Testing

| Item | State |
|------|-------|
| Test functions | 1,132 `test*` functions across `test/`. 41 of them take parameters, so Foundry fuzzes them. |
| Last full run | 2026-10-13, commit `6b954ae`, default profile: 1,149 tests in 78 suites. All passed, none skipped (415 s of test time, 7 min 30 s with the coverage build). |
| Fuzz | 1,000 runs by default, 10,000 on PR, 100,000 on merge. The seed is fixed (`0x5649`). |
| Invariant suites | 8 invariants in 3 suites (section 10). Depth rises by profile. |
| Fork tests | Pinned Base mainnet block. They need `RPC_BASE`. |
| Differential tests | 11 Python reference models in `test/differential/` check the on-chain maths. |
| Gas and size snapshots | `snapshots/*.json`. CI fails on any drift. This also gates EIP-170. |
| Coverage (measured) | 2026-10-13, commit `6b954ae`, the `make coverage` recipe (`src/` without mocks): **99.1% lines** (2617 of 2640), 97.8% statements, **87.7% branches** (465 of 530), 98.7% functions. |
| Coverage (lowest files) | Lines: `CoreLib` 94.6%, `VifiUSDCStorage` 95.0%, `ssAMMMath` 96.9%. Branches: `VifiUSDCStorage` 33.3%, `CoreLib` 40.0%, `TerminationLib` 50.0%, `ViFiLens` 60.0%, `OtcLib` 63.2%. |
| Coverage (floor) | Makefile minimum 95%. The CI file `buildspecs/coverage.yml` enforces 90%. `[TODO: align the two]` |

---

## 5. Security Review Scope

### Commit Hash

`[TODO: TEAM INPUT, exact commit hash for audit scope]`

### Repo URL

https://github.com/ViFiLabs/protocol

### In-Scope vs Out-of-Scope Contracts

Proposal. The team confirms.

```
src/
  MetaVifi.sol                 IN   core: custody, ledgers, all value-moving doors
  VifiKeeper.sol               IN   opens PoolManager locks for non-swap work
  ViFiFactory.sol              IN   builds a currency and its pools
  VifiGovernance.sol           IN   OpenZeppelin AccessManager plus role wiring
  ViFiLens.sol                 IN   read-only getters
  ViFiLensStorage.sol          IN
  lib/                         IN   AycLib, WaterfallLib, AirlockLib, TerminationLib,
                                    GuarantorLib, OtcLib, VARQLib, CoreLib, ReclaimProofUtils
  math/                        IN   ExitMath, GenesisMath, ssAMMMath, VARQMath
  hooks/                       IN   vpAMMHook, ssAMMHook, VARQHook
  ayc/                         IN   BaseAYCAdapter, ERC4626Adapter, SusdsAdapter
  oracle/                      IN   OracleGate, OracleZk
  vault/                       IN   VifiUSDC
  tokens/                      IN   FT, RT, SplitLeg
  utils/                       IN   Addresses, DataTypes, Errors
  interfaces/                  IN   types and events only
  mocks/                       OUT  testnet only
script/                        IN   deploy, prepare and propose scripts
test/                          OUT
lib/                           OUT  vendored: v4-core, v4-periphery, OpenZeppelin,
                                    uniswap-hooks, spark-psm, erc20-helpers (submodules);
                                    reclaim-contracts (a 7-file copy committed in this repository)
```

`lib/openzeppelin-contracts-upgradeable` is a submodule that no file in `src/`, `script/` or `test/` imports.
`[TODO: remove it, or keep it and say why]`

### Compatibilities

| Parameter | Value |
|-----------|-------|
| Solc | `0.8.30` for first-party code. v4-core pins `0.8.26`, so each file's pragma selects its compiler. |
| EVM version | `cancun` (EIP-1153 transient storage) |
| Compiler settings | `via_ir = true`, optimizer runs 200 |
| Chains | Base mainnet (8453) is the target `[TODO: TEAM INPUT, confirm]`. Base Sepolia (84532) holds a rehearsal deployment: [deployments/84532.md](./deployments/84532.md). |
| Other chains | `Addresses.sol` refuses any chain without a row (`UnsupportedChain`). |
| Upgradeability | None. The contracts have no proxy. Upgrade means deploy and migrate. |
| Linked libraries | Seven libraries are linked and reached by DELEGATECALL: `AycLib`, `AirlockLib`, `WaterfallLib`, `TerminationLib`, `OtcLib`, `GuarantorLib` and `VARQLib` (`Deploy.checkLibraryLinks`). `CoreLib` is internal and inlined. The `foundry.toml` comment still lists only the first four. |
| ERC-20 tokens | USDC (6 decimals) is the only asset. FT and RT have 18 decimals. vifiUSDC shares are ERC-4626 with ERC-2612 permit. |
| ERC-721 tokens | The core owns Uniswap v4 position NFTs (the vpAMM and ssAMM positions). |
| ERC-777 tokens | None |
| Token precision | Core maths works in 18 decimals. USDC is 6. Rounding favours the protocol. |
| Size limit | `MetaVifi` runtime is 24,099 B against the 24,576 B EIP-170 limit: 477 B spare (`snapshots/MetaVifiTest.json`). A fix that adds code can break deployability. CI gates this. |

---

## 6. Actors & Roles

Access control is OpenZeppelin `AccessManager`, wired by `VifiGovernance`. The core and the
keeper hold an immutable pointer to it and ask `canCall`. They do not inherit `AccessManaged`.

| Actor | Doors it can use | Delay |
|-------|------------------|-------|
| **Admin** | The structure: role table, target closure, the one-shot pointer doors (`setVault`, `setFactory`, `setKeeper`). Appoints the Owner and the Guardian. | None |
| **Owner** | Appoints and revokes the Curator and the Allocator. Sets vifiUSDC fees (`setFees`). Collects the manager purse (`collectManagerFee`). | None |
| **Curator** | Lists and delists AYC venues, sets OTC floors, creates currencies (and names each Issuer), sets vifiUSDC epoch timing, declares termination. Can also call `deployHubToHeadroom` above the Allocator's cap. | Configured delay, then a Guardian veto window |
| **Allocator** | `pushToHub`, `pullFromHub`, `deployIdle`, `deployHubToHeadroom` (inside its cap), `setOtcPremiumLimit`, `addDepth`, `removeDepth`. | None |
| **Guardian** | `pause` and `cosignTermination`. Can cancel scheduled Curator and Allocator operations. Appointed by the Admin, not the Owner. | None |
| **Keeper** | No role. `markYield`, `realizeForLoss`, `enforceTermination` and `convertExcessHeadroom` are permissionless. | n/a |
| **Issuer** | Named by the Curator at `createCurrency`. Funds the genesis rwaFiat leg and owns the genesis Guarantor shares. Must first approve `VifiKeeper` for the exact amount. | n/a |
| **Swappers** | `expansion` and `contraction` through any v4 router. Permissionless. | n/a |
| **Guarantors** | Add and remove ssAMM liquidity, claim rent. | n/a |
| **vifiUSDC depositors** | Deposit USDC, request and claim redemptions in epochs. | n/a |
| **Oracle submitters** | `OracleZk.publishRate` with a valid Reclaim proof. Permissionless. | n/a |

Pause: `MetaVifi.pause(isGlobal, ccy, duration)`, Guardian only. It stops the whole core or one
currency. The duration is capped by the immutable `pauseMax()` (canon: 7 days). The protocol is
live again when the window ends. A duration of 0 releases early. There is no `unpause`.

Details: [DESIGN-governance.md](./DESIGN-governance.md) and the `VifiGovernance.sol` header.
Role holders per chain: `config.toml`.

---

## 7. Protocol Details

| Question | Answer |
|----------|--------|
| Fork of an existing protocol? | No. It rents audited parts: Uniswap v4, OpenZeppelin `AccessManager` and `ERC4626`, Reclaim, Morpho, Sky PSM3. |
| Rollups? | Deployed on Base. No custom rollup logic. |
| Multi-chain? | Base mainnet and Base Sepolia only. No cross-chain messaging. |
| External oracles? | Yes. Reclaim Protocol ZK proofs of an approved HTTPS rate source, judged by `OracleGate`. No Chainlink or Pyth. |
| External AMMs? | Yes. Uniswap v4 `PoolManager`. The pools use ViFi hooks. |
| Zero-knowledge proofs? | Yes. Reclaim proofs for oracle rates. |
| Timelocks? | The Curator has an execution delay. The Admin and Owner have none. They must be timelock or multisig contracts (section 9). |
| Off-chain processes? | The Curator and Owner act through Safe batches. Anyone can run the keeper doors. Anyone can submit an oracle proof. Python models back the differential tests. |

---

## 8. Protocol Risks

| Risk category | Auditors evaluate? | Notes |
|---------------|--------------------|-------|
| Centralization | `[TODO: TEAM INPUT]` | Admin and Owner act with no delay. See section 9. |
| Rogue admin takes user funds | `[TODO: TEAM INPUT]` | The Admin can remap any door instantly. The Owner cannot touch the core except the purse. |
| Deflationary or inflationary tokens | No | USDC only. |
| Fee-on-transfer tokens | No | Not expected. |
| Rebasing tokens | No | Morpho vault shares grow in price and do not rebase. sUSDS on Base is a bridged ERC-20 that the adapter prices through PSM3. The adapters report value in USDC. |
| Pausing of external contracts | Yes | USDC can pause or blacklist. A venue can limit withdrawals. |
| Blacklisted users | Yes | A USDC blacklist on the core or a venue adapter can lock funds. |
| External oracle | Yes | Reclaim proofs. The gate applies a band, a move budget and staleness limits. |
| External venue | Yes | A venue can misreport, go silent or fail to pay. See issue #115. |
| EIP compliance | Yes | ERC-4626 and ERC-7540 (async redemption) on vifiUSDC. ERC-2612 permit. |

---

## 9. Known Issues

Open GitHub issues on this repository are known issues: https://github.com/ViFiLabs/protocol/issues

The caveats below are in the code, not in the issue list.

### 9.1 Governance caveats (documented, not enforced in code)

From the `VifiGovernance.sol` header:

- Nothing checks that the Admin or Owner is a contract. Both act with no delay. The Guardian cannot cancel them.
- The effective Curator timelock is at most the grant delay. The Owner can revoke and re-grant a Curator with any delay.
- Grant delays read zero for the first five days after deployment.
- Nothing in the role table is write-once. The Admin can remap any door instantly.
- Deployment refuses an Admin or Owner with no code (`Deploy.checkGovernanceCode`). That is a deploy-time check only.

### 9.2 Venue caveats

- The default Morpho Vaults V2 venue reports `maxWithdraw` as 0 while `withdraw` works. Its liquidity limit cannot be read (`ERC4626Adapter.withdrawableNow`).
- A contraction, `drawFloat` or claim can revert with `VenueCannotPay` or `FrictionExceedsFloat` when venues cannot pay or the float cannot absorb rounding.
- `navL()` and the buffer floor read vpAMM spot marks. A routed swap moves them.

---

## 10. Invariants

The code uses no invariant numbers. The list below comes from the design docs in
[protocol_design_docs](https://github.com/ViFiLabs/protocol_design_docs):

- **Canonical maths:** [core-maths section 2](https://github.com/ViFiLabs/protocol_design_docs/blob/main/research/mathdocs/core-maths.md), the standing identities.
- **Canonical runtime checks:** [overview tech spec section 8](https://github.com/ViFiLabs/protocol_design_docs/blob/main/tech-spec/overview-tech-spec.md#8-invariant-enforcement-the-v1-post-hook-universalized), checks I1 to I10.
- **Derived presentations (not authoritative):** `mechanism-mechanics/ledger.md`, `varq.md`, `vault.md` and `governance.md`.

The spec asks for one close-assert on all of I1 to I10 after every mutating call.
`MetaVifi` has no such checkpoint. It runs per-call checks, and issue #81 (closed) records which check covers which invariant.
A search of `src/` finds no runtime check for I1, I2, I5 and I7. They hold by construction or are asserted in tests.

### 10.1 Standing identities

| ID | Invariant | Status on main |
|----|-----------|----------------|
| I1 | Four-term escrow: `E_U = S_U + Q_U + B_U + H_U` | `E_U` is computed as this sum (`ViFiLens`). Summed in tests by `test/BackingBound.sol`. |
| I2 | Fiat conservation: `S_F = W_F + Y_F + Z_F` | `W_F` is derived as `ft.totalSupply() - Y_F - Z_F` (issue #81). |
| I3 | R location: `S_R = X_R + Z_R`, with no user-held R | `CoreLib.assertLocations` reverts `RLocationInvariantViolated` unless `rt.totalSupply() == X_R + Z_R`. `test/RLocationInvariant.t.sol`. |
| I4 | Headroom: `S_U >= S_R`, so `C_U = S_U - S_R >= 0` | `CoreLib` reverts `HeadroomNegative` when it computes `C_U` and `S_U < S_R`. |
| I5 | Coverage: `V_R(X_R) + V_R(Z_R) + V_F(Y_F) + V_F(Z_F) + V_F(W_F) = S_R` (a theorem, core-maths Prop 1) | A theorem that follows from I2 and I3. No runtime check. |
| I6 | Removal bound: `X_R >= Delta^max_R(W_F)` before a depth removal | `AirlockLib` reverts `RemovalExceedsResidual`. Contraction is exempt by construction. |
| I7 | Singleton backing: `M_U = A_U + T_U + sum E_U(i) <= value(USDC) + value(AYC)` | Asserted in tests (`Ayc.t.sol`, `Impairment.t.sol`, `BackingBound.sol`). The runtime ruling belongs to issue #184. |
| I8 | ssAMM coverage and segregation: reserves are exactly owned by the Guarantor shares, and ssAMM swaps move no protocol bucket | Held by construction at the ssAMM hook (issue #81). `test/ssAMMInvariant.t.sol`. |
| I9 | Modality checksum: `W_F = W^tkn_F + sum X^syn_F` | Retired. FT is a real ERC-20 (issue #81). |
| I10 | Proxy mirror: `fiatProxy.totalSupply() == W^tkn_F` | Retired (issue #81). |

Two more standing identities in core-maths section 2 are not in the I1 to I10 list:

| Invariant | Status on main |
|-----------|----------------|
| vpAMM constant product: `X_R * Y_F = k` | Pool math of the Uniswap v4 pool. `test/vpAMMHookInvariant.t.sol` checks that no outsider reaches the pool or moves `navL()`. |
| Escrow balance: `E_U = NAV_LP + B_U + NAV_U` (a theorem, core-maths Prop 8) | A theorem. No runtime check. |

The code adds three checks that the spec lists nowhere:

| Check | Where |
|-------|-------|
| Fiat location: the core holds at least `Z_F` of FT | `CoreLib.assertLocations` reverts `FLocationInvariantViolated`. |
| OTC fills leave the FT supply unchanged | `OtcLib` reverts `OtcFiatLocationInvariantViolated`. |
| The payer's token reaches the core in full on every swap | `VARQLib._collect` reverts `UnderPaid` if the balance rises by less than the amount owed. |

### 10.2 Guarded and structural invariants

These come from the design docs. This document does not check how `main` enforces each one.

| Invariant | Source |
|-----------|--------|
| No user-held R. Nobody may introduce an R term for users. | core-maths section 3, after Prop 1 |
| Segregation: no rwaFiat term in `M_U`, the singleton bound or the coverage identity. A wrapper freeze cannot touch backing. | core-maths section 5.7, `ledger.md` |
| Access: vifiUSDC redeems from `A_U` only. Value returns to the float only through `H_U -> A_U`. | core-maths section 5.4, `vault.md` |
| The oracle cannot move the ledger. A price update changes repricing state, not buckets. | `ledger.md` |
| Seniority is mechanical: Vault, then Beta, then Fiat. The forced realization stage cannot be vetoed. | core-maths section 5.5, `ledger.md` |
| Zero-delta closure: no lock ends with a non-zero currency delta. | `governance.md` |
| Immutability: no selector, module or proxy slot changes after deployment. | `governance.md` |
| Bounded discretion: every role power sits inside a compiled-in range, and the pause expires by itself within 7 days. | `governance.md` |
| Partition closure under fees: `nu + pi + phi + psi = M_U` (core-maths Prop 12). | `governance.md` |
| Contraction never reprices: `P_R' = P_R` for every exit (core-maths Prop 5). | `varq.md` |
| No naked burn: `Z_R` leaves only by exercise with fiat or by termination cancellation. | `varq.md` |
| The funding clamps outrank the funding rule. | `varq.md` |
| Share operations are price-invariant: deposits and fulfilments leave the share price unchanged (core-maths Prop 10). | `vault.md` |
| NAV composition: `N = A_U + sum V_L(S_L(i))` at every read, never cached. | `vault.md` |
| Queue neutrality: no request stores a price, and no loss is allocated through the queue. | `vault.md` |
| Partition-respecting exits: an unstake leaves `sum B_U` and `sum V_F(W_F)` unchanged. | `vault.md` |

The design docs describe the vault's asset-moving doors as `putFloat` (in) and `drawFloat` (out).
The current code also has `reserveFloat`, `releaseFloat` and `accrueManagerFee` as vault seams.
`[TODO: TEAM INPUT, confirm the access invariant still holds for these seams]`

---

## 11. External Dependencies

| Dependency | Use | Risk | Notes |
|------------|-----|------|-------|
| Uniswap v4 (`PoolManager`, `PositionManager`) | All pools, swaps and positions | Medium | Addresses in `src/utils/Addresses.sol`. |
| Uniswap Universal Router, V4Quoter, Permit2 | Swappers' route and quotes | Low | Periphery. The core does not call them. Tests walk swaps through them. |
| OpenZeppelin Contracts, `uniswap-hooks` | `AccessManager`, `ERC4626`, `BaseCustomCurve`, `BaseHook` | Low | Vendored submodules. |
| Reclaim Protocol | ZK proofs for oracle rates | High | Witness network trust model. `OracleZk` checks provenance. `OracleGate` applies policy. The verifier sources are a 7-file copy in `lib/reclaim-contracts/`, taken from the earlier MVP. |
| Morpho Vaults V2 (Steakhouse Prime USDC) | Default AYC venue | Medium | Liquidity limit is unobservable (section 9.2). |
| Sky PSM3 and sUSDS | Second AYC venue | Medium | Holds finite inventory. It can refuse large deposits. |
| Circle USDC | The only asset | Medium | Can pause or blacklist. |
| Spark `spark-psm` interfaces | PSM3 calls | Low | Submoduled, not hand-written. |

Rented-infrastructure notes: [docs/sepolia-recon.md](./docs/sepolia-recon.md).

---

## 12. Previous Audits and Reports

| # | Audit | Link |
|---|-------|------|
| - | No external audit | `[TODO: TEAM INPUT, auditor and dates]` |
| - | Internal adversarial reviews of single PRs (for example PR #229, branch `audit/pr229`) | `[TODO: TEAM INPUT, link the review reports if they exist]` |

---

## 13. Resources

- Design: [DESIGN.md](./DESIGN.md), [DESIGN-custody.md](./DESIGN-custody.md), [DESIGN-governance.md](./DESIGN-governance.md), [DESIGN-vault.md](./DESIGN-vault.md), [DESIGN-termination.md](./DESIGN-termination.md), [DESIGN-varq-v4-surface.md](./DESIGN-varq-v4-surface.md), [DESIGN-varq-exact-io.md](./DESIGN-varq-exact-io.md), [DESIGN-createCurrency.md](./DESIGN-createCurrency.md)
- Specs and maths: [protocol_design_docs](https://github.com/ViFiLabs/protocol_design_docs)
- Deployments: [deployments/84532.md](./deployments/84532.md) and `broadcast/`
- Explainer videos and articles: `[TODO: TEAM INPUT]`

---

## 14. Simple Security Checklist

| Check | State |
|-------|-------|
| Latest major Solidity version | `0.8.30` |
| Established libraries | Yes. OpenZeppelin and Uniswap v4. |
| Tests for happy paths and reverts | Yes |
| Fuzz and invariant tests | Yes (section 4) |
| Static analysis (Slither) | No Slither step in the Makefile, `buildspecs/` or `.github/`, and no `slither-disable` comments in `src/`. `[TODO: run Slither, triage, record the result here]` |
| Other automated checks | `forge fmt --check`, `forge lint` (unsafe-typecast), event-surface and contract-layout checks, size and gas snapshot gates. The `forge lint` step cannot fail (see below). |
| Deploy scripts in scope | Yes (section 5) |
| NatSpec on public and external functions | `AGENTS.md` section 5 puts full NatSpec in the interfaces. Interfaces exist for the core, lens, vault, governance, oracle and AYC. `VifiKeeper`, `ViFiFactory` and the hooks have none (issue #221), so their NatSpec sits in the implementation. A line-based scan flags 20 of 249 external and public functions in `src/` with no NatSpec above them. Ten are declarations inside interfaces inlined in `MetaVifi` (6), `VifiUSDC` (3) and `ssAMMHook` (1). Two are `getHookPermissions` overrides. Eight need NatSpec: the six external functions of `AycLib` and `SplitLeg.mint` and `burn`. `[TODO: add NatSpec to the eight]` |
| No compiler errors or warnings | **No.** The build succeeds with 11 compiler warnings. Six are first-party. See "Tool results" below. |
| Spellcheck | `[TODO: TEAM INPUT]` |
| Assembly | One block: `OracleZk.sol` line 124, marked `memory-safe`. |
| `unchecked` blocks | None in `src/` |
| `public` to `external` where possible | Seven public non-view functions. Six override an inherited public function (`ssAMMHook.addLiquidity`, `removeLiquidity`, and vifiUSDC `deposit`, `mint`, `redeem`, `withdraw`). The seventh, `VifiUSDC.rollOpenEpoch`, is called internally. |
| Pre-audit review of direct doors (CEI and reentrancy) | **Not done.** Issue #56. Its review artifact is meant for the auditors. |
| Checks, effects, interactions, invariants (FREI-PI) | Yes. `AGENTS.md` makes it a rule. The core asserts locations at the end of each door. |
| Outside sanity check before the paid audit | `[TODO: TEAM INPUT]` |
| Written security assumptions | Section 6, section 9.1 and the `VifiGovernance.sol` header |
| Areas of uncertainty for auditors | Proposal in section 17. `[TODO: TEAM INPUT, confirm]` |

### Tool results

Run on 2026-10-13 at commit `6b954ae`, with Foundry `1.8.1` (the CI pin).
The commands are in the table. Re-run them on the audit commit.

| Tool | Result |
|------|--------|
| `forge build --force --skip 'test/**' --sizes` | Passes in 65 s. 11 solc warnings. Six are first-party: shadowed declaration at `src/math/ssAMMMath.sol:28`, a function that can be `view` at `src/lib/WaterfallLib.sol:378`, and four in `script/helpers/Deploy.sol` (lines 439, 726, 901, 1138). Five are in vendored code (OpenZeppelin `ERC4626.sol`, four unreachable-code warnings, and one unused parameter in `uniswap-hooks`). |
| Forge's built-in lint, printed during the build | `src/`: 163 warnings and 230 notes. `script/`: 48 warnings and 65 notes. The largest warning groups in `src/` are `unused-return` (26), `require-revert-in-loop` (26), `block-timestamp` (21), `reentrancy-events` (17), `reentrancy-no-eth` (15) and `calls-loop` (12). |
| `forge lint --only-lint=unsafe-typecast src` (the CI step) | 4 warnings, exit code 0. They are the `uint64(block.timestamp)` casts at `VifiUSDC.sol:271` and `:492` and `VifiUSDCStorage.sol:208` and `:213`. None has a disable comment. The step passes no `--deny` option, so it never fails. The tripwire described in `buildspecs/pr.yml` does not fire. |
| `forge fmt --check`, `tooling/check_event_surface.py`, `tooling/check_contract_layout.py` | Pass. |

---

## 15. The Rekt Test

| # | Question | Answer |
|---|----------|--------|
| 1 | All actors, roles and privileges documented? | **Yes.** Section 6 and `DESIGN-governance.md`. |
| 2 | All external services, contracts and oracles documented? | **Yes.** Section 11 and `Addresses.sol`. |
| 3 | A written and tested incident response plan? | **No.** A Guardian pause exists and `test/Pause.t.sol` covers it. There is no runbook. `[TODO: TEAM INPUT]` |
| 4 | The best ways to attack the system documented? | **Partly.** The design files record attack paths and the economic reasoning. There is no single threat model. `[TODO: TEAM INPUT]` |
| 5 | Identity checks and background checks on employees? | **Yes.** |
| 6 | A team member with security in their role? | **Yes.** 0xumarkhatab. |
| 7 | Hardware security keys for production systems? | **No.** The testnet uses a multisig setup. The team will replicate it on mainnet. |
| 8 | Key management needs multiple humans and physical steps? | **Partly.** On Base Sepolia every role is a Safe. Mainnet holders are not set. `[TODO: TEAM INPUT]` |
| 9 | Key invariants defined and tested on every commit? | **Yes.** Section 10. The PR gate runs the `pr` profile. |
| 10 | The best automated tools used? | **Partly.** Fuzz, invariant, differential and fork tests run in CI. Slither is not in CI. |
| 11 | External audits and a bug bounty? | **No.** None yet. `[TODO: TEAM INPUT]` |
| 12 | Avenues for abusing users considered? | **Partly.** Section 9. `[TODO: TEAM INPUT]` |

---

## 16. Post-Deployment Planning

| Question | Answer |
|----------|--------|
| Bug bounty program? | None. The protocol is pre-launch. |
| Monitoring solution? | Not configured. |
| Suggested monitoring targets | Oracle staleness (`OracleGate.isStale`), pause events, scheduled and executed Curator operations, role grants, `AdapterUnreadable` events, `VenueCannotPay` and `FrictionExceedsFloat` reverts, termination declarations |
| Incident response team | The protocol team. |

---

## 17. Suggested Focus Areas

Proposal from the code and the open issues. The team confirms.

| Area | Why | Where |
|------|-----|-------|
| Lock and flash accounting | `expansion` and `contraction` run in a lock the caller holds. The core never unlocks. One transaction can open several locks. | Issues #234 and #276. `DESIGN-varq-v4-surface.md` |
| DELEGATECALL libraries | Seven linked libraries (section 5) run on the core's storage through storage pointers. | `foundry.toml`, `docs/extraction-spike.md` |
| Venue calls inside a swap | A contraction can call a venue inside the swapper's lock. Friction books against the float. | `MetaVifi._makeDeliverable`, `AycLib.fund`, issues #115 and #259 |
| Impairment and termination | The waterfall stops at stage 3. Termination must settle exactly. | Issues #184, #264 and #273. `DESIGN-termination.md` |
| Fixed-point rounding | USDC has 6 decimals and the maths uses 18. Exact-in and exact-out sizing uses closed forms. | `DESIGN-varq-exact-io.md`, `test/differential/` |
| Hook binding and pool admission | Hooks are mined and bound once. The factory admits them by what they report. | Issues #277, #278 and #285 |
| Oracle trust chain | A Reclaim proof proves origin, not correctness. The gate applies the policy. | `OracleZk`, `OracleGate` |
| Access model | The caveats in section 9.1 | `VifiGovernance.sol` |

---

## 18. Open Items Before the Audit

| Priority | Item |
|----------|------|
| High | Pick the audit commit and freeze scope (section 5) |
| High | Name the canonical spec at that commit (section 1) |
| High | Run Slither, fix or disable each result with a reason, and add a CI step (section 14) |
| High | Do the pre-audit hardening pass and commit its artifact (issue #56) |
| High | Decide the mainnet Admin and Owner setup (sections 6 and 9.1) |
| High | Fix or accept the open high-priority issues (section 9) |
| Medium | Make the `forge lint` CI step able to fail: pass `--deny warnings`, and fix or disable the four `uint64(block.timestamp)` casts first (section 14) |
| Medium | Fix the six first-party compiler warnings (section 14) |
| Medium | Add a root `README.md` (section 4) |
| Medium | Align the coverage floor: 95% in the Makefile, 90% in CI (section 4). The measured line coverage is 99.1%. |
| Medium | Keep size headroom in mind: `MetaVifi` has 477 B spare (section 5) |
| Medium | Add NatSpec to the eight functions in section 14, and decide on interfaces for `VifiKeeper` and `ViFiFactory` (issue #221) |
| Medium | Fix the `foundry.toml` comment that lists four linked libraries instead of seven (section 5) |
| Medium | Write the Rekt Test answers marked TODO (section 15) |
| Low | Remove or explain the unused `openzeppelin-contracts-upgradeable` submodule (section 5) |
