# ViFi Protocol: Audit Readiness

**Status**: Not ready for an audit. Facts checked against `main` at commit `ba7913f` on 2026-10-27. Every High item in section 15 is closed. The protocol is ready when every Medium and Low item is closed or waived in writing to the auditors.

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
| nSLOC | **4,996** in the 66 in-scope files (4,819 in the 39 files outside `src/interfaces/`) |
| Complexity score | **4,316** (3,932 without interfaces) |
| Method | `solidity-code-metrics` 0.0.28 on a copy of `src/` without `src/mocks/`, the scope in section 5. `script/` is out of scope and not counted. 10,483 lines, 3,549 of them comments. Largest: `MetaVifi` 765, `VifiUSDC` 493. |
| Security review timeline | Not set. See section 11. |

nSLOC by directory, largest first. The complexity column is the same tool's score.

| Directory | Files | nSLOC | Complexity |
|-----------|------:|------:|-----------:|
| `src/lib/` | 10 | 1,592 | 1,280 |
| `src/` (root) | 6 | 1,416 | 1,304 |
| `src/vault/` | 2 | 571 | 482 |
| `src/hooks/` | 3 | 461 | 360 |
| `src/oracle/` | 4 | 264 | 232 |
| `src/utils/` | 3 | 202 | 30 |
| `src/interfaces/` (with `core/`, `erc7540/`) | 27 | 177 | 384 |
| `src/ayc/` | 4 | 148 | 133 |
| `src/math/` | 4 | 129 | 85 |
| `src/tokens/` | 3 | 36 | 26 |
| **Total** | **66** | **4,996** | **4,316** |

<details>
<summary>nSLOC by file</summary>

| File | nSLOC | Complexity |
|------|------:|-----------:|
| `src/MetaVifi.sol` | 765 | 610 |
| `src/vault/VifiUSDC.sol` | 493 | 428 |
| `src/hooks/ssAMMHook.sol` | 330 | 265 |
| `src/lib/AycLib.sol` | 248 | 245 |
| `src/lib/ReclaimProofUtils.sol` | 232 | 234 |
| `src/VifiKeeper.sol` | 231 | 217 |
| `src/lib/VARQLib.sol` | 199 | 157 |
| `src/ViFiFactory.sol` | 187 | 187 |
| `src/lib/WaterfallLib.sol` | 180 | 120 |
| `src/lib/AirlockLib.sol` | 172 | 152 |
| `src/lib/OtcLib.sol` | 147 | 94 |
| `src/oracle/OracleGate.sol` | 141 | 110 |
| `src/lib/CoreLib.sol` | 133 | 89 |
| `src/lib/TerminationLib.sol` | 133 | 81 |
| `src/VifiGovernance.sol` | 122 | 178 |
| `src/utils/DataTypes.sol` | 112 | 1 |
| `src/ViFiLens.sol` | 101 | 106 |
| `src/hooks/VARQHook.sol` | 89 | 77 |
| `src/lib/GuarantorLib.sol` | 82 | 79 |
| `src/vault/VifiUSDCStorage.sol` | 78 | 54 |
| `src/oracle/OracleZk.sol` | 73 | 75 |
| `src/lib/ThetaClockLib.sol` | 66 | 29 |
| `src/utils/Errors.sol` | 54 | 1 |
| `src/ayc/BaseAYCAdapter.sol` | 53 | 52 |
| `src/math/ssAMMMath.sol` | 46 | 33 |
| `src/ayc/SusdsAdapter.sol` | 45 | 40 |
| `src/hooks/vpAMMHook.sol` | 42 | 18 |
| `src/oracle/OracleGateStorage.sol` | 40 | 43 |
| `src/interfaces/IMetaVifi.sol` | 37 | 35 |
| `src/utils/Addresses.sol` | 36 | 28 |
| `src/ayc/ERC4626Adapter.sol` | 35 | 28 |
| `src/math/GenesisMath.sol` | 35 | 17 |
| `src/math/VARQMath.sol` | 32 | 23 |
| `src/tokens/SplitLeg.sol` | 18 | 14 |
| `src/interfaces/core/IOTCDesk.sol` | 16 | 7 |
| `src/math/ExitMath.sol` | 16 | 12 |
| `src/ayc/BaseAYCAdapterStorage.sol` | 15 | 13 |
| `src/interfaces/IVifiUSDC.sol` | 12 | 59 |
| `src/interfaces/IOracleGate.sol` | 11 | 27 |
| `src/ViFiLensStorage.sol` | 10 | 6 |
| `src/oracle/OracleZkStorage.sol` | 10 | 4 |
| `src/tokens/FT.sol` | 9 | 6 |
| `src/tokens/RT.sol` | 9 | 6 |
| `src/interfaces/core/IAYCRegistry.sol` | 9 | 17 |
| `src/interfaces/IOracleZk.sol` | 8 | 11 |
| `src/interfaces/core/ITerminator.sol` | 8 | 17 |
| `src/interfaces/core/IBindings.sol` | 6 | 13 |
| `src/interfaces/IViFiLens.sol` | 5 | 35 |
| `src/interfaces/core/IRegistry.sol` | 5 | 7 |
| `src/interfaces/core/IVARQ.sol` | 5 | 5 |
| `src/interfaces/IBaseAYCAdapter.sol` | 4 | 19 |
| `src/interfaces/core/ICircuitBreaker.sol` | 4 | 9 |
| `src/interfaces/core/IGuarantor.sol` | 4 | 11 |
| `src/interfaces/core/IManagerFees.sol` | 4 | 3 |
| `src/interfaces/core/IRealizer.sol` | 4 | 9 |
| `src/interfaces/core/IRent.sol` | 4 | 5 |
| `src/interfaces/erc7540/IERC7540.sol` | 4 | 12 |
| `src/interfaces/IRateSource.sol` | 3 | 5 |
| `src/interfaces/IVARQCallback.sol` | 3 | 3 |
| `src/interfaces/IVifiGovernance.sol` | 3 | 3 |
| `src/interfaces/core/IAdmin.sol` | 3 | 7 |
| `src/interfaces/core/IAirlock.sol` | 3 | 17 |
| `src/interfaces/core/ICustodian.sol` | 3 | 27 |
| `src/interfaces/core/IDeprecated.sol` | 3 | 5 |
| `src/interfaces/core/IDepth.sol` | 3 | 13 |
| `src/interfaces/core/IThetaSync.sol` | 3 | 3 |

</details>

## 4. Setup and Tests

| Item | State |
|------|-------|
| Toolchain | Foundry `v1.8.1` (the CI pin), git submodules, Python 3 with `mpmath==1.3.0` (differential tests), `RPC_BASE` (archive Base mainnet URL for fork tests) and `RPC_BASE_SEPOLIA` (Base Sepolia URL, CI uses `https://sepolia.base.org`). The `DeployGenesis`, `CurrencyAdmission` and `Sepolia` suites read `RPC_BASE_SEPOLIA` in `setUp`, so they fail without it. They fork the chain head with no block pin, so they need no archive node and their results can change with the chain. Commands: [README.md](./README.md) (build, test) and [script/README.md](./script/README.md) (deploy). |
| Tests | 1,308 `test*` functions, 44 of them fuzzed. Fuzz runs: 1,000 default, 10,000 on PR, 25,000 on merge, all on one fixed seed, and 100,000 nightly on a fresh seed per night. A few fork-heavy tests carry lower per-profile caps. 8 invariant tests in 3 suites. 11 Python differential models. Fork tests pin a Base block. Committed gas and size snapshots fail CI on drift (this also gates EIP-170). |
| Last full run | 2026-10-27, `ba7913f`: 1,331 tests in 87 suites (`FOUNDRY_PROFILE=pr FORGE_SNAPSHOT_CHECK=true forge test --isolate`). All passed, none skipped, no snapshot drift. |
| Coverage | **99.1% lines** (2831 of 2857), 97.9% statements, **89.3% branches** (527 of 590), 98.4% functions (`make coverage` recipe, `src/` without mocks, 1,325 tests in 86 suites, all passed). Lowest branch coverage: `VifiUSDCStorage` 33%, `CoreLib` 45%, `OtcLib` 63%. `RT` reports 0% because its code is the same as `FT` except for the name, so the report credits the shared bytecode to `FT` (100%). The Makefile and `buildspecs/coverage.yml` both enforce a 95% line floor over `src/` without `src/mocks/`. |

## 5. Security Review Scope

**Commit:** `ba7913f145e9967e7a9e6b409f799cd2058e46e8`, the latest `main` on 2026-10-27, pinned at code freeze (issue #305).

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
| **Curator** | Lists and delists AYC venues (at most five, each listing checked against the one-transaction gas bound of the vault's path to a mark, with room to double any one venue's gas caps), steps their exposure caps inside the ramp, raises their gas caps (the gas arguments of `stepAdapterCap`, up and never down, inside a compiled maximum, with no ramp wait; each venue's caps are set at listing from its own `config.toml` row at about twice its measured use), sets OTC floors, creates currencies against the OracleGate pinned when the factory is deployed (names the Issuer), sets vault epoch timing. | The Curator execution delay, then the Guardian can cancel. Base Sepolia sets it to 0. No mainnet value yet: the team sets it before the mainnet deploy (issue #307). |
| **Curator**, oracle re-anchor | `OracleGate.resetAnchor(id, minPrint, maxPrint)`: a one-step move of any size to the latest proven print of the bound request, when that print is outside the band of the live rate. The approved range, the Curator delay and the Guardian's cancel bound each reset. No cap limits the width of the range. The reset waits the one-hour activation delay and charges the window's whole move budget for ordinary prints. That budget does not limit another reset. A reset executed in the window's last hour loses its charge before it goes live. | The Curator execution delay, then the Guardian can cancel. |
| **Curator**, termination | `declareTermination`, within seven days of the Guardian's latest co-sign. | None. `VifiKeeper` checks Curator membership and skips the delay. |
| **Allocator** | `pushToHub`, `pullFromHub`, `deployIdle`, `deployHubToHeadroom`, `setOtcPrices`, `addDepth`, `removeDepth`. `setOtcPrices` sets the OTC desk's two absolute door prices; zero turns a door off. It refuses a non-zero price below half the live street price, and any non-zero price while the currency's fee is zero. It never writes the reverse mark. Either depth direction moves `nav()` by at most 10 bps of its pre-call value. They share a seven-day cooldown across currencies and wait while any redemption epoch is eligible but unpriced, not only the settlement epoch. This limits the rate of change, not the depth level held across a later strike. `addDepth` also requires an Allocator-supplied band around the live vpAMM price. `removeDepth` also limits the decrease in that currency's full-exit RT quote to 25 bps per call. | None |
| **Guardian** | `pause`, `cosignTermination`. A new co-sign restarts its seven-day validity. Cancels scheduled Curator and Allocator operations. | None |
| **Anyone** | `expansion`, `contraction`, `markYield`, `realizeForLoss`, `enforceTermination`, `convertExcessHeadroom`, `publishRate` (with a Reclaim proof), `OracleGate.poke` (judges the stored print and commits a pending print whose delay has passed), Guarantor liquidity, vifiUSDC deposits and redemptions. | n/a |
| **Issuer** | Named by the Curator. Funds the genesis USDC stake (10% of the provision) and the rwaFiat seed. Consents with one Permit2 batch signature. | n/a |

`pause(isGlobal, ccy, duration)` is Guardian only. It stops the core or one currency. The duration is capped by the immutable `pauseMax()` (canon: 7 days). It ends by itself. There is no `unpause`.

Termination closes the currency's ssAMM swaps. Guarantors can request removal and release their shares after the cooldown, or use `claimBook` to take active and pending shares in kind immediately. They can still collect accrued rent. FT holders can burn FT through `claimFiat` to collect USDC at the locked rate.

## 7. Protocol Risks

| Risk | Auditors evaluate? | Notes |
|------|--------------------|-------|
| Centralization | Accepted for v1 | The Admin and the Curator are multisigs. V1 stays carefully centralized behind multisig access. V2 aims to decentralize step by step with governance token holders. |
| Rogue admin takes user funds | Accepted for v1 | Same reason. The Admin can remap any door instantly. The Owner cannot touch the core except the purse. |
| Odd tokens (fee-on-transfer, rebasing, pausable, blacklist) | Yes, for rwaFiat | USDC, Morpho shares and sUSDS are known. Each currency adds an rwaFiat token that the Curator chooses. See the rwaFiat assumptions below. |
| External pause or blacklist | Yes | USDC can pause or blacklist. A venue can limit withdrawals. |
| Oracle | Yes | Reclaim proofs. The gate applies a band, a move budget, staleness limits and a one-hour activation delay. A step beyond the band needs a Curator reset to a proven print. |
| External venue | Yes | A venue can misreport, go silent or fail to pay (issue #115). |
| OTC desk pricing | Yes | The desk clears at the core's own prices and never at a posted price: a forward fill at the lower of the street price recorded at the block's first core touch and the live mint price, a reverse fill at the higher of that street price and the live street price. A door opens only while the recorded street price is at or above the Allocator's price for it, the live street price is within 10 bps of the recorded one, the mint price is not above the street price, and the rate is fresh with no print pending. The reverse door also needs the recorded price within one fee of a high-water mark that decays by one fee every seven days, and no setter call changes it. The desk cannot be on while the fee is zero. |
| EIP compliance | Yes | ERC-4626, ERC-7540 and ERC-2612 on vifiUSDC. |

**rwaFiat tokens.** The Curator names the rwaFiat token of each currency in `createCurrency` (`ViFiFactory.CurrencyParams`). On Base mainnet the repo sets one: cNGN, 6 decimals (`Addresses.sol`, `config/ngn.config.toml`). The other currencies have Base Sepolia mocks only.
`VifiKeeper` moves the token with `safeTransferFrom`, and the ssAMM books the amount it asks for (`ssAMMHook._getAmountIn`). No code compares balances before and after. `test/RwaFiat.t.sol` and two ssAMM ledger tests in `test/ssAMMLiquidity.t.sol` check cNGN against the rules below on the pinned Base fork. The same file runs a fee-on-transfer mock and a rebasing mock through the real keeper and PoolManager path. With a fee, the genesis seed and a later deposit revert, because the core receives less than it must pay. After a negative rebase, custody is under the ledger and the exit that needs the missing fiat reverts, and those exits stay blocked. In both cases the book pays out no fiat that it does not hold. The code assumes that each admitted rwaFiat:
- delivers the full amount on every transfer (no fee, no burn)
- does not rebase
- reports a fixed `decimals()` of 18 or less (`UnsupportedDecimals` refuses more)

The code does not enforce these rules on-chain. A pause or blacklist by the rwaFiat issuer can block the deposits and payouts of that token.

cNGN meets the three rules at Base block 50,753,601: a transfer and a `transferFrom` deliver the full amount and leave the supply unchanged, a year and a million blocks change no balance, and `decimals()` is 6. cNGN is an ERC-1967 proxy. Its implementation is `0x941360b66CcB94012e85225639476B43999C6cf3`, and its proxy admin `0x639e6756f129B3bb67961488E10daD3A3380aF83` can replace the logic, so the result holds for that implementation only. The implementation has a `pause()` function, and the token is not paused at that block. The Curator checks every later rwaFiat token before naming it: see "Adding a currency" in [script/README.md](./script/README.md).

Guarantors carry their rwaFiat's credit risk at par. If the wrapper fails while the currency is live, arbitrage can trade the failed token for the book's vFiat before a pause or termination takes effect. The Guarantor book bears the wrapper credit loss, so the vault and vFiat holders retain their claims. Wrapper failure is handled through a governance termination decision. The theta clock responds to changes in booked reserve coverage, which can stay constant through a wrapper failure. [Wrapper-death runbook](https://github.com/ViFiLabs/protocol_design_docs/blob/main/runbook/02-wrapper-death-termination.tex)

## 8. Known Issues

Open GitHub issues on this repository are known issues: https://github.com/ViFiLabs/protocol/issues

The code also has these caveats (`VifiGovernance.sol` header, venue adapters):
- Nothing checks that the Admin or Owner is a contract. Both act with no delay, and the Guardian cannot cancel them. The Admin can remap any door instantly.
- The effective Curator timelock is at most the grant delay. Grant delays read zero for the first five days.
- The Morpho Vaults V2 venue reports `maxWithdraw` as 0 while `withdraw` works. `fund` asks the first venue that refused its pull once more, after the later venues have paid. A payout can still revert with `VenueCannotPay` when two partly liquid venues both report 0 or more than they can pay. A contraction can also revert with `FrictionExceedsFloat`. An AYC adapter refuses a withdrawal that consumes more than its USDC payment plus two raw units. If a coarse venue cannot pay a part within that bound, the core tries to empty it in one full pull; if that fails, it tries the next listed venue. A successful full pull can bring in more USDC than the immediate payout needs. An Allocator who deploys again into a venue that refused a part pull pays that venue's deposit rounding again.
- An AYC adapter refuses a deposit that the venue credits more than two raw USDC units below the USDC sent, and `deployIdle` then reverts. A venue with coarse shares or a deposit fee is therefore refused, and the deploy script also refuses an ERC-4626 venue whose share unit is worth more than one raw USDC at listing. The deposit credit is the rise in the venue's gross value (`_grossValueUSD()`), not in the capped `valuationInUSDC()`. A donation to a low-supply venue can make deployments into it revert, and the refusal leaves the float whole. On a fresh low-supply venue where the core holds no shares, a donor can force a refusal of a 50,000 USDC deployment for a net cost of 0.5 USDC (seed 1 raw unit, donate 1,000,000 raw units) or 0.001 USDC (seed 1 USDC, donate 1,000 USDC), while the shares stay few. This costs liveness only and loses no funds, and the Allocator deploys into another venue. Once the core holds 50,000 USDC in a venue at par, a donation of 100,000 USDC did not refuse a deployment of 10,000 USDC. Fee-charging venues are unsupported.
- The runtime deposit bound is the real control for an AYC venue. The listing check (`previewDeposit(1e6) >= 1e6`) binds only through `DeployAycAdapter` and `ProposeListAdapter`, and a hand-written Safe batch skips it. The check is stricter than the bound: a 6-decimal yield vault at share price 1.2 is refused at listing, although the adapter accepted 200 of 200 odd deposits into such a vault in an independent test. The sUSDS tolerance of two raw units has no margin left near a rate of 2; this is an estimate, more than ten years away [A]. Each accepted deposit may cost the float up to two raw units, and three on a venue's first use, so a permissionless sweep needs a minimum size (#299).
- `deployIdle` keeps the buffer floor idle: it refuses a deposit that leaves the core's idle USDC below `floatBufferFloor()` (1% of `navL()`) with `AYC__BufferFloorBreached`, after the venue's exposure cap check. The floor is read when the call starts and moves with `navL()`. It binds idle USDC, which includes the dollars reserved for redeemers and each currency's escrow, so the floor is the only slice a deployment must leave idle. `pushToHub` and genesis still read `deployableFloat()` (the unreserved float less the floor). The buffer floor is not a redemption guarantee: whether reserved redemption dollars may sit in a venue is an open question (OPEN-14 in the vifiusdc tech spec). Today they may, and the vault pays a claim by pulling from the venues (`VenueCannotPay` if they cannot cover it). A loss past the vault claim that reaches the reservation is a separate item (Cyfrin #39, #409). `deployIdle` now reads `navL()`, so its gas grows with the number of registered currencies.
- Each AYC venue call the core makes, except `deposit` and `sweep`, runs under that venue's own gas caps: a read cap (`valuationInUSDC`, `priceUpdatedAt`, `withdrawableNow`, `principal` and the listing checks) and a withdrawal cap (`withdrawExact` in `fund`, which covers the full-pull fallback and the retry). The Curator names both in the venue's admission row at listing, inside a compiled range (reads 50,000 to 1,200,000 gas, withdrawals 150,000 to 3,000,000 gas), and can only raise them afterwards with the gas arguments of `stepAdapterCap` (a call that keeps the exposure cap leaves the ramp alone), through the Curator delay and the Guardian's cancel. Each venue has its own caps: `config.toml` carries a row `[ayc.gas.<chainId>.<venue>]` for each venue (the venue address in lowercase hex), `Deploy.resolveAdmissionParams` reads the row of the venue being listed, guards both values against the compiled range, and refuses a venue with no row by name [T: `NetworkConfig.t.sol`]. Each cap is twice the heaviest call measured for that venue at the pinned block and at the chain head, rounded up to the next 10,000 (cold calls, one per transaction): Morpho Prime read 149,888 and withdrawal 364,173, both at the pinned block 50,753,601, give 300,000 and 730,000; sUSDS read 44,978 and withdrawal 139,803, both at the chain head, block 63,350,733, give 90,000 and 280,000 [T: `logs317/mon2.log`, `logs317/mon4.log`, `REMEDIATION.md`]. The compiled minimums (50,000 and 150,000) are below the sUSDS caps so that a lighter venue can be listed too; the maxima are unchanged. At twice its use a venue sits at about half of its cap (Prime 50% and 50% at the pinned block and 44% and 45% at the chain head, sUSDS 50% and 50%; a second run at block 63,360,126 read sUSDS at 45,091 and 140,142 gas, 50.1% of its caps, because its cost moves from block to block [T: `logs317/mon4.log`, `logs317/mon3.log`]), so its cost can grow by about a fifth before the monitor warns (60% of the cap), by about half before the monitor fails (75%) and to double before the cap bites; the monitor (`test/AYCGasMonitor.t.sol`, run at the chain head) is the Curator's signal to raise a cap with `stepAdapterCap`, and the raise itself waits the Curator delay. A venue that burns its gas, or grows heavier than its cap, reads as silent or refuses until the Curator raises its cap. While it is silent a payout skips it, a mark books nothing for it, and `delistAdapter` reverts `AYC__UnreadableVenue`, and the USDC it holds stays in it, because nothing in the core pulls from a venue outside a payout. In the delay window the venue stays silent as described: a payout above idle USDC that needs it reverts `VenueCannotPay`, and when a read cap is exceeded the venue counts as frozen after the first mark, so the vault takes no deposits and prices no epoch for the venue's freeze window (`fulfillEpoch` is refused as well as `deposit` and `mint`). No value is lost or misbooked, because the venue stays at its last mark. A listed venue is trusted to answer a read the same way within one transaction; a venue that does not can shift a small amount between an epoch's reservation and the manager fee purse until the next `fund`, with no loss. The one-transaction bound is checked again when the raise runs, so a listing that lands between scheduling and execution can make a scheduled raise revert `AYC__GasBudgetTooLarge`. A venue that never answers cannot be removed in this round: the forced delist (#318) is deferred, bounded by the Curator's admission checks and the gas monitor, and will be fixed before the next audit (owner commitment). The registry holds at most five venues (`AYC_MAX_VENUES`; the sixth listing reverts `AYC__VenueLimitReached`). What bounds a listing and a gas raise is the deepest path the protocol itself takes to a mark, with every venue spending its full caps in every read. That path is the vault's `fulfillEpoch` (and `deposit` and `mint` for the first part): the vault reads every venue twice before it asks for the mark (`aycStatus` in `_requireNotFrozen`, `_impairmentResidual` inside `vaultLiquidity`), the mark's floor check then sits six frames below the vault's entry (vault, keeper, `PoolManager.unlock`, keeper callback, core, `WaterfallLib`, `AycLib.snapshot`, each keeping 1/64 of the gas it forwards), and `fulfillEpoch` reads every venue twice more after the mark: the float reservation and the fee booking, both inside `_settleFees` (`fulfillEpoch` funds the epoch once; before `7d356de` it funded it twice, a third pass that the bound did not count). A deposit while an epoch is still owed makes the same two passes after its mark. A venue read is up to three capped calls (valuation, price time, principal), and the mark reserves four reads a venue. The bound holds the larger of the gas the mark's floor check needs behind the reads before it and those frames, and the whole of what `fulfillEpoch` uses, wrapped in the three relay frames of a smart-account caller [A: the allowance]. Its constants are `AYC_MARK_FRAMES` 6, `AYC_VALUE_READS` 3, `AYC_VAULT_PRE_PASSES` 2, `AYC_VAULT_POST_PASSES` 2 and an overhead of 150,000 gas plus 40,000 a venue; the overhead is fitted to the least call gas measured by bisection for `markYield`, `deposit`, `fulfillEpoch`, `enforceTermination` and `declareTermination` with honest venues on 2 to 10 venues (the overhead inside the frames was 28,000 + 7,000 a venue for the mark, 86,000 + 7,000 for the termination doors and 100,000 + 33,000 for the deposit) and rounded up [T: `logs317/m1.log`, `f317-fit2.py`]. The first arm of the bound (the floor check behind the reads, six frames down) counts the overhead twice and never decides at a venue set the registry admits; the second arm decides. The mark-path pins run the heaviest path: the launch fees (25 bps entry and exit), an epoch the float cannot fund in one call, every venue spending its full caps in every read, and a count of the valuation calls each venue gets (five in `fulfillEpoch` and in a deposit while the epoch is owed: two before the mark, the mark, two after) [T: `AYCMarkPathBase`]. At five venues, Prime and sUSDS at their caps and three more at the sUSDS caps, with every venue at its full caps the measured least gas of the vault paths is `deposit` 9,367,089, `fulfillEpoch` 9,305,566 and `markYield` 2,845,681; at two venues at the suite caps (300,000 and 750,000) `deposit` 9,059,475, `fulfillEpoch` 8,997,953, `markYield` 2,722,636 (100,000-gas resolution, no relay frame) [T: `logs317/pin3.log`, `AYCMarkPathLaunchSetTest`, `AYCMarkPathBoundTest`]. `listAdapter` reverts `AYC__GasBudgetTooLarge` unless that path fits one transaction with the venue set including the new venue, and `AYC__NoRaiseRoom` unless it still fits with each venue taken alone, the new one included, at twice its two gas caps (`AYC_RAISE_ROOM_FACTOR`), each held at its compiled maximum. The raise (`stepAdapterCap`) is held to the plain bound only. How many venues are admitted, from the library through `listAdapter` [T: `AycLibGasCaps.t.sol`, the `test_launch_*` tests]: the launch pair, Prime at 300,000 and sUSDS at 90,000 read caps, needs 6,783,013 gas of 16,777,216 (11,815,231 with one venue doubled) and is listed; three more venues at the sUSDS caps are listed behind it, five venues needing 11,437,815 (16,470,035 with one doubled), and the sixth listing reverts `AYC__VenueLimitReached`, so at the launch caps the limit of five is the one that binds; instead of those light venues, a second venue at Prime's caps is refused `AYC__NoRaiseRoom` (16,889,386 with one doubled, although the plain figure 11,857,167 fits). At the suite caps (300,000 and 750,000 gas) the room rule admits two venues and the plain bound three [T: `test_model_theBoundAdmitsThreeVenuesAtTheSuiteCapsAndTheRoomRuleTwo`]. The largest read cap Prime can be raised to beside sUSDS is 895,813 under the plain bound (pinned), and 618,313 for Prime beside four sUSDS-capped venues (pinned at five venues) [T: `test_launch_theLargestRaiseOfPrimeBesideSusds`, `AYCMarkPathLaunchSetTest`]. Had `fulfillEpoch` kept its duplicate funding and the bound counted the third pass instead (`AYC_VAULT_POST_PASSES` 3), the launch pair would still be listed (8,009,616; 13,985,377 with one doubled) with one more light venue (three in all), and a fourth venue would be refused [A: `f317-calc2.py`, not run through the library]. A raise to the edges above is followed by a deposit and a `fulfillEpoch` through three relay frames at 2^24 gas with every venue at its full caps [T: `AYCMarkPathBase` tests]. Under that bound, at an admitted venue set, a gas-burning venue cannot stall the mark, a deposit, a mint, a `fulfillEpoch`, a termination door or a view: they complete at 2^24 gas through three relay frames with every venue at its full caps, and also after one venue is raised to the largest admitted cap [T: `AYCMarkPathBoundTest`, `AYCMarkPathLaunchSetTest`, `AYCTerminationPathBoundTest`]. `declareTermination` is shown from the Curator directly; a Safe adds two frames of the three allowed. What the bound does not cover: the escalation inside `markYield` (the write-down pass and the forced close of every due currency), a payout's own loop, and the three passes a claim makes over every venue before its payout loop (`redeem` reads every venue in `_claimable`, and `drawFloat` reads them again in `maxDraw` and in `_impairmentResidual`). The mark and the write-down of a raise revert `AYC__GasBelowFloor` when the gas left at the start of their venue loop is below the sum of the caps of every call they can make over the listed venues, times 64/63. `fund` does not reserve every venue up front: before each venue it asks, and before the retry, it reverts `AYC__GasBelowFloor` when the gas left is below that venue's own capped calls times 64/63 (2,092,699 gas for a first ask at Prime's caps and 751,747 at sUSDS's; 1,351,112 and 467,302 for the retry; 2,133,334 and 1,371,429 at the suite caps). The revert undoes the whole call, so a payout that stops partway leaves no payment, watermark or pending gain behind [T: `test_fund_aRefusalAtTheSecondVenueUndoesTheFirstVenuesPayment`]. Payment order is unchanged. At two venues at the suite caps a full-cost burner costs the payout about 2.07 million gas, so even with both venues burning the loop fits the transaction: a payout at 2^24 gas is paid or refused by name (`VenueCannotPay`), and the floor error is reached only when the caller sends less gas [T: `AYCPayoutBurnersTest`]. I did not run the burner count at the launch caps, which are lower, nor at five venues. The remedy for a burner is to delist it: closing it (`stepAdapterCap` to zero) stops new deposits but leaves it in the payout loop, and a venue that never answers cannot be delisted (#318), so a burner that holds value and never answers keeps costing every payout its gas until #318 lands. A forced termination marks once per currency it closes, and each mark first needs the whole mark floor again (owner ruling 2026-11-28: unchanged). The count of twelve currencies in one transaction at 2^24 gas, 8,047,077 gas used, was measured with honest venues (Prime's adapter and a cash venue, at the suite caps, no failure up to the twelve tested; a count past twelve was not run) [T: `AYCForcedCloseLimitTest`, `logs317/fc1.log`]. A venue that spends its full caps lowers it, because each close then reads that venue and marks again: about five with one full-cap suite-cap venue beside the losing one [A: arithmetic of the audit, not run]. The auditor measured eight currencies at five venues and three at ten, with honest venues [S: audit-317c]; I did not re-run it at five venues. Past the limit the whole forced close reverts `AYC__GasBelowFloor`, the permissionless `markYield` and `realizeForLoss` revert with it, and the loss stays unbooked until governance splits the close: the Guardian co-signs and the Curator calls `declareTermination`, one currency per transaction. `MAX_CLAIM_FRICTION` (10 raw units) and the venue cap (5) fit together: a part pull of an adapter loses at most `AYC_WITHDRAW_FRICTION_MAX` (2 raw units), a venue pays a claim at most once per payout and the full-pull fallback loses nothing, so five coarse venues lose exactly 10, which does not revert. Five venues are now listable at the launch caps, so a later change of the venue cap must check this constant (it is 2 x the cap) [T: the vault pays a claim short by exactly 10 and refuses 11 in `test_redeem_aClaimShortByExactlyTheCapIsPaidAndOneMoreReverts`; four units withheld through two real venues in `test_redeem_aLossOnEachPartPullIsWithheld`; not run through five real venues]. The lever for more venues than the caps admit is the vault's double read before a mark (and the reads after it in `fulfillEpoch`): the bound counts them because they run at the venues' real cost [A: model, `f317-model8.py`, not built]. A deposit and a sweep keep the caller's gas, because only the Allocator and the Curator start them.
- AYC payouts retain an emptied venue's unmarked loss for the next mark, while an empty venue counts at zero if its price source goes silent. Value paid above an open venue's watermark remains pending gain until a mark can credit live currency escrow from readable backing. A closed venue adds no pending gain. The vault's pricing and priced-claim gates tolerate at most one raw USDC unit of aggregate valuation residue; a claim may pay that unit less. A mark books a loss only against the unreserved float, so when a fulfilled epoch reserves the whole float, a mark cannot clear that unit and it survives the mark. The holder of the reserved claim bears it: one raw unit (0.000001 USDC) at most, on the final draw. The venues' quote rounding causes it, a caller cannot repeat or enlarge it, and the draw tolerance covers one unit only (`test/AYCConservation.t.sol`). A final one-unit claim can close with no USDC paid. For admitted adapters whose declared per-venue rounding bounds hold, the core carves the aggregate quote buffer beyond one unit from unreserved `aU` on first use. Delisting an empty venue lets a replacement reuse that buffer. This bounds independently rounded quote residue to one unit before a mark; real value losses still require a mark when the residual exceeds one unit. The Curator must verify each adapter and its underlying venue math, including upgrades, because a declaration alone cannot enforce the bound. The reserve is slack, not a locked buffer. After a real two-unit loss that the reserve absorbs, two sub-unit roundings can leave a residual of two units and close vault pricing until the next mark. This costs liveness only, because `markYield` is permissionless (`test/AYCRoundingReserve.t.sol`).
- A venue's value above its gain ceiling is not counted. It is not in `valuationInUSDC`, the AYC total or any payout, and a full pull of the counted value leaves it in the venue. Delisting the venue sweeps its whole position to the core as idle USDC. The swept USDC has no basis and no watermark, so it renews no gain allowance, is not booked as yield and moves no ledger; it is slack under the float. The sweep redeems every share or token the venue holds, so a venue that cannot redeem (an illiquid vault, a PSM3 pocket without the USDC, an sUSDS rate below par) keeps the delisting from going through. A transfer to a venue after its delisting is not swept; the Curator lists the venue again and delists it again to recover it. A pull at the ceiling floors the remaining basis, so the cut rounds up and the ceiling can fall by up to two raw units more than the USDC paid. `AycLib.fund` books that as friction and the float pays it, up to the two-unit withdrawal tolerance per pull, while the venue keeps the value above the ceiling. A balance too small to buy one raw USDC unit stays in an sUSDS venue.
- The exact-in exit buys back whole dollars of redemption token, one wei under the solver's root, and parks the fiat it does not use in `Z_F`; the holder's USDC changes only when the root is an exact whole dollar, by one raw unit. The pool's rounding rarely exceeds the room that leaves, but an exit whose root sits a few wei above a whole dollar can still revert `ExerciseShortfall` by a few wei at low rates, as an exit of exactly what a whole-dollar expansion minted can (4 wei short at rate 5). That costs liveness only: the call reverts whole and an exit 1e9 wei smaller clears (`test/ContractionExactIn.t.sol`). After a full exit, a drained VFE that is alone in the registry has a capacity gauge one raw unit under its unmet loss when the venue is a total loss, so the raise closes it (`test/Termination.t.sol`).
- Theta termination is due when theta is below its floor and the net breach total reaches one grace window. Time below the floor counts net of paused time, and a stretch below saves at most one grace window when it ends. Each second above the floor takes half a second off the saved total, rounded up once per stretch above, and the record clears at zero. Pauses do not slow this run-down; whether a pause should stop the clock is not ruled ([design docs issue 115](https://github.com/ViFiLabs/protocol_design_docs/issues/115)). A dip that lasts no time cannot close a currency that has spent any time above the floor since its last stretch below. When a full grace window is on record, a dip held for half the time spent above the floor since, rounded up, still closes it, and the holder's profit comes from the termination lock reading spot `rho` (issue #374). A saved total can take two grace windows above the floor to run out, and a lift of L seconds delays a due close by at most L plus half of L, rounded up, not counting paused time.
- Every FT holder claims at one locked termination rate, so a trade before the close moves that rate for all holders alike and gives the trader no better rate than any other holder (Cyfrin #29, [ViFi #374](https://github.com/ViFiLabs/protocol/issues/374)). The core reads `rho` from the vpAMM spot when the close executes, adds `pR`, and writes the sum to `lockedD` once. An expansion before the close lowers `rho`, so it lowers `lockedD`, and every FT then claims more USDC. The vault bears the effect: its termination take falls by at most `rho / (pR + rho)` of the claims, because `lockedD` cannot fall below `pR`. That is 4.8% at a 5% premium. On a Base fork at `gamma` 20 bps and a 5% premium, with a terminating currency of 1,000,000 USDC provision beside a second currency, the largest fall was 16,220 USDC of a 1,005,024 USDC take (1.61%), at an expansion of 2,000,000 USDC [T]. Through the governance door it reached 1.97% at 4,500,000 USDC [T]. In Cyfrin's state (100,000 USDC provision, `gamma` 30 bps) the fall peaks at 1,473.81 USDC at an expansion of 200,000 USDC, and at 750.76 USDC of a 3,498.50 USDC take after a covering raise [T]. At a 50% premium the fall reached up to 24% of the take [T, a separate run, not pinned by a test]. With the oracle rate below `pR` the expansion also moves `pR`, and that part is the Cyfrin #1 effect. The owner accepted this bound. Three ways to close it were measured and not taken: locking at the exit-average rate (it ends the gain, but pays every holder about 1.16% less of the claim at a 5% premium and changes the rate rule), capping the rate against a checkpoint (by reasoning, not run: it does not help when the trader can move the rate before the checkpoint, as the Issuer can), and flooring it at the OTC mark (it underpays holders for weeks after a fall of the street price). `test/TerminationLockBound.t.sol` pins the bound.
- The last vault claim can pay up to 10 raw USDC units less than `maxRedeem` reports. This happens when the venue rounds against the vault and no free float is left to absorb it. A claim that loses more than 10 units reverts with `ClaimFrictionTooHigh` (issue #333).
- `nav()` prices vault shares from the gross, rounded-up exit value of circulating FT, floored
  per live currency. A reversible VARQ round trip at an unchanged protocol rate does not
  move that price beyond settlement rounding. `navL()`, `navLP()` and the buffer floor retain
  vpAMM spot marks, which a routed swap moves. A termination pays at the spot lock and can
  lower the exit-value NAV. `deposit`, `mint` and `fulfillEpoch` stop while any live currency has a
  valid Guardian co-sign, theta below its floor, or a net theta breach record at least halfway to
  the grace window. Requests, priced claims and VARQ stay open. `maxDeposit` and `maxMint` return 0 while that
  gate holds. Forced termination through a loss
  mark has no pending window, and the spot termination lock remains movable (#374). It
  closes a currency only when the unbooked loss passes the unreserved float plus the live currencies'
  exit-value equity, read before the raise pulls any depth. While the oracle rate `O_R` equals the protocol
  rate `P_R`, a VARQ trade before the mark moves that threshold by its vault fee share and nothing else
  (#386). With the two apart, the first expansion re-prices `P_R` and moves the threshold by more than its
  fee. Measured on a 100,000 USDC provision at 20 bps, an expansion of 100,000 USDC or more moved the
  threshold, beyond the fee, by -129.06 USDC at an oracle 1% below the genesis rate, by +126.47 USDC at 1%
  above, by -3,203.79 USDC at 20% below and by +2,122.96 USDC at 20% above. That is about 0.13% to 3.2% of
  the provision. This is the same transfer as Cyfrin #1, and it pays an attacker only while the spot
  termination lock is movable (#374). It is an accepted caveat.
  A loss that equity covers but the pools
  cannot raise stays pending. `deposit`, `mint`, `fulfillEpoch` and `setFees` then refuse with
  `Vault__LossNotMarked`. Claims on epochs priced before the loss pay nothing as well, because
  `VifiUSDC._claimable` returns 0 while the backing is below the reservations. Redemption requests stay open.
  Time alone does not place the remainder, and neither do `realizeForLoss`, depth calls or a vpAMM price
  move. A recovery of the venue places it, and so do USDC sent to the core, fee income at the vault's share
  of each fee, and closing another currency, which spends that currency's vault take on the remainder. A
  caller who holds an expansion in place before the mark can leave a remainder that an honest mark would
  have placed, and unwinding the expansion does not place it. The loss band that leaves a remainder is
  1,168.60 USDC wide on the 100,000 USDC fixture. At an assumed launch size of two currencies with
  1,000,000 USDC each it is about 23,372 USDC, about 1.2% of provision (an estimate, not a measured
  launch figure). No timer ends a remainder. The smallest remainder measured is 2 raw units (0.000002
  USDC): a fully drained currency that is alone in the registry, after a total venue loss. It freezes the
  same four vault operations until the next `markYield`, from any caller, which leaves 1 raw unit, inside
  the rounding dust the vault tolerates, and reopens them. That was measured in this one state. The
  escalation backstop is tracked in protocol issue #416 and comes after the audit. Allocator
  depth operations may still move exit value by up to 10 bps per call, spaced at least seven days
  apart. The Owner cannot set entry plus exit fees below 50 bps, five times that cap. That floor
  covers one depth call only while unpaid redemption obligations plus pending fees stay under 80% of
  `nav()`. With 90% queued, a 10 bps NAV move moved the share price by 87.3 bps. The depth
  `addDepth` checks an Allocator-supplied vpAMM price band in the keeper transaction.
  `removeDepth` thins the pool under circulating FT. Later exits incur more slippage,
  and the fiat those holders overpay remains in the pool for the vault. The Allocator
  path limits the loss of that currency's full-exit RT quote to 25 bps per call.
  Forced loss realization can also thin the pool and uses a separate, uncapped path.
- Entries close while any live currency's theta is below its floor (owner ruling 2026-11-25). `deposit`, `mint` and `fulfillEpoch` stop, because that state is the termination trigger. Redemption requests, priced claims and VARQ stay open. The ssAMM is permissionless, so whoever holds enough of one currency's fiat can move that currency's theta. In practice that is its issuer, and the cost is the ssAMM cost of that move.
- The exposure-cap ramp reads live AUM, which includes venue valuations. A donation, or a deposit in the same transaction as the step, lifts the ramp bounds by their share of it. A raised cap still needs the Allocator to deploy into it.
- The ramp checks the 40% ceiling only when a cap is written. If AUM falls later, a stored cap can exceed 40% of AUM, and the Allocator can still deploy up to it. A Curator cut waits the Curator delay; the immediate brake is the Guardian's global pause, which stops `deployIdle`.
- `OracleGate` serves an accepted print only one hour (`ACTIVATION_DELAY`) after it accepts it, so a print published inside a transaction never prices that transaction. Until then the live rate is served. At the deadline `rate` and `isStale` serve the print by time alone, with or without a poke. A newer print inside the hour replaces the pending one only if it passes the band and the move budget measured from the live rate, and it keeps the first deadline. The protection relies on a newer reading being published within the hour: if nobody publishes one, the older reading goes live for every trader. A newer reading more than one band from the live rate does not replace the pending print: the pending print goes live first, and the newer reading one delay later. A print that does not change the rate goes live at once. `tau_stale` counts from when a rate goes live, and a pending print does not refresh it. A retune does not re-judge a pending print. A change of proof request deletes the stored print and a pending print still inside its delay. It commits a pending print past its deadline as the live rate, because the gate already serves it.
- While a print waits, its rate is public. During that hour anyone can buy rwaFiat through expansion and the ssAMM at the live rate. A Base fork probe at `gamma` 20 bps measured 459 bps more cNGN at a 5% move (7,270,994.59 against 6,951,852.81 after activation) and 919 bps more at a 10% move. Turning that cNGN into USD needs an outside cNGN market. The activation window is an accepted residual (owner ruling 2026-11-22).
- Staleness does not change the funding rate: `lambda` remains the protocol rate divided by the last accepted reference rate, with the same headroom limit on subsidies and the same below-par issuance. When caution is wanted during staleness, the Guardian pauses the VFE.
- A real source step above 25% (`BAND_BPS_MAX`) fails the band at every guard. Until the Curator acts, the currency turns stale after `tau_stale`, and issuance continues against the last accepted rate unless the Guardian pauses the VFE. The recovery path is `OracleGate.resetAnchor`: the Curator Safe publishes a fresh official proof and executes the reset in one transaction ([script/README.md](./script/README.md), "Re-anchoring the oracle after a large step"). The reset adopts the print stored at execution, not at scheduling, so the approved range must cover the drift during the Curator delay. A careless range can adopt a poisoned print inside it. While the reset waits its hour, every newer print is refused, so an honest reading in that hour waits for the reset to go live. A rebind in that hour deletes the reset and keeps its budget charge.
- Forward-pump residual. A holder of fiat can sell it through the core, which lifts the street price, and buy the desk's forward capacity at the lifted price in the next block. At the pre-pump price the result is positive: at most the capacity times the price move, less fees. On the Base fork at `gamma` 20 bps, with a capacity of 35,000 USDC and a pump of 4,000, 8,000 and 16,000 USDC of fiat, the result was +24.5, +126.7 and +368.1 USDC. The same pump lost 314, 273 and 203 USDC with the desk off. The result is a mark against a price nobody pays: vFiat has no outside market, so the vault loses real value only if some outside buyer pays about the pre-pump price for the fiat. A mint price under the street price shrinks the residual but does not remove it. With the mint price 0, 25, 50, 100 and 200 bps under the street price, pumps of 8,000, 16,000 and 19,000 USDC ended at +126.72, +368.11 and +478.23; +91.14, +332.59 and +442.71; +55.51, +297.01 and +407.14; -15.90, +225.71 and +335.84; and -159.32, +82.50 and +192.62 USDC. Every cell is under the capacity times the price move, which at 0 bps is 238.69, 587.24 and 760.04 USDC for the three pumps. The owner accepted this residual.
- The desk serves at spot. A fill hands over parked assets at the spot price and does not run through the vpAMM as a normal expansion or contraction does, so a buyer or seller the desk fills avoids the pool's price impact by design. This is not a leak, and it is why a desk-on actor can end above its desk-off result. The invariant campaign counts that saving as an allowance, measured from the desk-off core's price impact on the same action.
- Open, not ruled: cumulative extraction by repeated cycles. The forward-pump residual has a bound per pump, the capacity times the pump's price move. Repeated cycles of pump, forward buy, push and reverse sell have no recorded bound. An independent three-cycle search (seed 956, Base fork, `gamma` 20 bps) ended +931.35 USDC above the desk-off result, about +683 USDC net of the inventory cost. Whether more cycles stay inside a cumulative form of the per-pump bound has not been measured, and no bound is claimed.
- Reverse door price. A reverse fill clears at the higher of the block's street price and the live street price. The hub therefore pays a seller at most the fiat's value at the vault mark `S`, the marginal street price. That can be more than the ordinary exit pays, which charges the pool's price impact. Measured on the Base fork at `gamma` 20 bps, a sale through the open door paid 0.24, 3.94, 26.11 and 115.73 USDC more than the same sale with the desk off, for sales of 500, 2,000, 5,000 and 10,000 USDC of fiat: 0.05%, 0.20%, 0.52% and 1.16% of the sale.
- After a real fall of the street price by `d`, the reverse door stays shut for `T x (d - g) / (g x (1 - g))`, with `T` seven days and `g` the fee: about 10.5 days for 50 bps at 20 bps. Only the decay re-opens it. No Allocator call does. A held push earns at most `(I + m) x g x hold / T` more than with the desk off, where `I` is the pusher's inventory and `m` the push. An independent review attacked the reverse mark and this bound and found no break of an invariant. It re-ran the flow model with the decaying mark: the worst case was a loss of 78 USDC per 90 days on a provision of 100,000 USDC, inside the acceptance line of 0.5% of provision.
- Mark ratchet. The observer raises the reverse mark on every core touch, not only the first in a block. One transaction can therefore raise it: a swap lifts the street price, a small expansion touches the core at the lifted price, and the lift is undone. The reverse door then stays shut for days. It needs no inventory and can be flash-funded. It costs about 0.6% of the notional, three fees at `gamma` 20 bps: the forward fill, the exit and the unpumping mint. Measured on the Base fork at `gamma` 20 bps: a notional of 3,000 USDC costs 17.97 USDC and shuts the reverse door for 14 days, 10,000 USDC costs 59.74 USDC for 83 days, and 30,000 USDC costs 179.19 USDC for 593 days. No role can lower the mark: `setOtcPrices` never writes it and only the decay lowers it. The cost is desk liveness only. A refused fill falls through to the ordinary exit, every user gets the desk-off result, and no invariant breaks. It is the same class as the held push above, which also shuts the door for days, here atomic and without capital at risk. `test_observer_raisesTheMarkOnALaterTouchInTheBlock` pins that the mark rises on a later touch.
- Launch rule for the desk's door prices and capacity. A launch-size run (1,000,000 USD of provision per currency, `gamma` 20 bps, one currency, a lower bound from a search) found that the most a trader earns from the gap between ordinary pricing and the desk depends on where the Allocator posts `pRev` and how much capacity the desk has. With `pRev` at or above 99.2% of the launch street price (4 x `gamma` below it), the best loop found earned 0 at 5%, 10%, 25% and 35% capacity. At 98.0% it earned 0.212% of provision per 90 days at 10% capacity, 0.479% at 25% and 0.644% at 35%, which is past the acceptance line of 0.5%. If an Allocator re-posts after a trader has pushed the street price down, the same loop earned 0.18% to 0.24% at 10% capacity. Until [protocol#415](https://github.com/ViFiLabs/protocol/issues/415) puts these limits in the setters, they are an operating rule: post `pRev` no lower than 4 x `gamma` below a reference the trader cannot move in one cycle (never the live street price), keep the desk's capacity at 25% of provision or less, keep `gamma` at 20 bps or higher, and keep the seven-day decay. Fees offset part of the transfer: with the fee split at 60% to the vault and 40% to the Guarantors, about 19% of the gross transfer.
- The desk's checks read the live street price, which a swap in the same block can move. The block price is taken at the first core touch of a block, so a move after it past 10 bps shuts both doors for the call. `addDepth` records the block price before it mints, because off parity it moves the street price. A termination closes the currency's OTC entries before anything moves, and `removeDepth` leaves the street price unchanged to rounding.
- The OTC desk does not fill while an oracle print is pending, a Curator reset included. A print stays pending until someone calls the permissionless `OracleGate.poke`, also after its deadline, so after each activation the desk stays shut until a keeper pokes.
- `OracleGate` measures freshness from the signed claim time, not from the time the source observed the rate. If the source stalls, new proofs stay fresh and the `tau_stale` fallback does not start. Accepted for the audit (issue #351, Low: it needs the official source to fail without notice).
- The mainnet role holders and delays are not set (issue #307). The team creates the Safes and sets the delays before the mainnet deploy, not before the audit.
- The team reviewed the reentrancy and CEI paths of the direct doors and found no exploitable bug (issue #56). The review is the plan on the branch `docs/reentrancy-cei-plan`. It is not merged into `main`, and it reads the code at `bc3fd31`. It ranks every external-call site, and it tests two paths with a hostile rwaFiat token. This is not a guarantee that there are no reentrancy bugs. The plan lists the hostile-token tests that are still to write.
- The team waives the stateful invariant suite over the core's money flows until after the audit (issue #341). The auditors should treat it as not done.
- A step to zero from a nonzero cap closes a venue for good. A venue listed at zero is open. It books losses and no gain, and no later step raises its cap. Its real yield reaches idle USDC through `fund` and is never booked as yield. It returns only by emptying, delisting and listing again.
- VARQ trades carry no on-chain slippage bound (Cyfrin #40, Low). An integrator's minimum or maximum must come from a quote read before the trade, never from the oracle rate. A buy pays the mint at the oracle rate plus a vpAMM leg at spot, which an earlier trade through the core in the same block can move, so an oracle-rate minimum leaves that leg open to a sandwich. A sell is priced on the supply ratio and the vpAMM spot price, not on the oracle rate, so an oracle-rate minimum can revert an honest sell. The stock v4 router fixes every hop's price limit at the extreme, so a limit honoured in `VARQHook` would have no effect. The guidance is in [script/README.md](./script/README.md), "Post-deployment smoke test".
- A silent venue that still holds a position counts at its watermark, and the mark lets a watermark sit off the venue's last trusted read: a fall that slack covers keeps its watermark, and opposite moves in one mark net. A watermark above the last read can hide a later real loss elsewhere, up to that gap, from the vault's NAV. The loss stays unbooked until the venue answers, and the next mark then books it. If the venue never answers, nothing books it until the Curator write-down tracked in #318, which is not built yet. A watermark below the last read makes the mark book the covered drop against `aU`, and when the venue answers it books the same amount back into `sU`: `nav()` returns to its value with no silence, and `aU` stays lower by the drop. The bound is per silent venue, the gap between its watermark and its last trusted read, and `test/AYCSilentWatermark.t.sol` checks it on a Base fork (Cyfrin #42, Low, acknowledged).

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
| I4 | Headroom: the USD supply never falls below the R supply. | `CoreLib` reverts `HeadroomNegative` when it computes the headroom. Expansions and depth additions apply the pre-trade funding rate up to the oracle crossing, then issue the remainder at par. Above-par issuance spends at most the available headroom and returns to par when that limit binds. Below-par issuance adds to headroom. |
| I5 | Coverage: the R supply equals the value of everything that backs it (theorem, Prop 1). | Follows from I2 and I3. No runtime check. |
| I6 | Removal bound: the pool keeps enough R to serve an exit of the whole circulating supply. | `AirlockLib` reverts `RemovalExceedsResidual`. |
| I7 | Backing: the USD that the vault answers for never exceeds the value of its USDC and AYC. | Tests only (`Ayc.t.sol`, `Impairment.t.sol`, `AYCEmptyVenue.t.sol`, `AYCUnbookedGain.t.sol`, `AYCMarkOrder.t.sol`, and the stateful `AYCConservation.t.sol` campaign over the core, vault and keeper). Runtime ruling: issue #184. |
| I8 | ssAMM reserves are owned by the Guarantor shares. | By construction at the hook. `test/ssAMMInvariant.t.sol`. |
| I9, I10 | Wrapper sum, proxy mirror. | Retired (FT is a real ERC-20). |

Also in core-maths section 2: the vpAMM keeps its constant product (Uniswap v4 pool math; `test/vpAMMHookInvariant.t.sol`) and the escrow balance (theorem, Prop 8).
The code adds three checks. `FLocationInvariantViolated`: the core holds at least the parked fiat, `Z_F`, in FT. `OtcFiatLocationInvariantViolated`: OTC fills keep the FT supply. `test/OtcDeskInvariant.t.sol` runs one actor against a desk-on core and a desk-off core: every fill clears on the vault's side and within a band (a forward fill at no more than the live mint price, which can sit well under the street price, and within a band of the lower of the two; a reverse fill at no less than the street price and within a band of it), a fill taken whole leaves the supply alone, and an actor valued at the start price gains no more with the desk on than with it off beyond three terms: the spot-price saving on filled actions, the forward-pump residual and the held-push allowance above. The saving is measured from the desk-off core's same action, and it carries over to later actions as their size times the gap the fill left between the two cores' street prices, because the same trade at a different price is worth a different amount at the start price. This is a first-order allowance, not a proof: it is as large as that gap, so the fill-by-fill checks below carry the clearing rules. The campaign also checks fill by fill that no forward fill takes the parked fiat under the Curator's floor and that no reverse fill clears while the block's price is more than one fee under the decayed mark. `UnderPaid`: the payer's token arrives in full.

The design docs (`mechanism-mechanics/`) name more structural invariants. This document does not check how `main` enforces each. Ledger: no user-held R, no rwaFiat term in `M_U`, the oracle cannot move the ledger, seniority is Vault then Beta then Fiat. Pricing: contraction never reprices (Prop 5), no naked burn of `Z_R`. Vault: share operations are price-invariant (Prop 10), NAV is never cached, vifiUSDC redeems from `A_U` only. Governance: zero-delta closure, bounded discretion, the pause expires by itself.

The vault has five `onlyVault` doors. Only `putFloat` (USDC in) and `drawFloat` (USDC out) move tokens. `reserveFloat`, `releaseFloat` and `accrueManagerFee` only change ledger buckets (`aResU`, `aU`, `tU`), so the access invariant holds for them.

## 10. External Dependencies

| Dependency | Use | Risk | Notes |
|------------|-----|------|-------|
| Uniswap v4, OpenZeppelin, `uniswap-hooks` | Pools, swaps, positions, `AccessManager`, `ERC4626`, hooks | Medium | Addresses in `src/utils/Addresses.sol`. Vendored submodules. |
| Reclaim Protocol | ZK proofs for oracle rates | High | Witness network trust. `OracleZk` checks origin, and that the claim names the verifier's current epoch, so a witness set Reclaim has rotated out cannot sign a print. Every bound verifier must expose `currentEpoch()`; the Base verifier reports epoch 1 (one witness). `OracleGate` applies policy and is the only rate source for currencies admitted by the factory. The core binds its factory once, so replacing the gate requires deploying a new core. |
| Morpho Vaults V2 (Steakhouse Prime USDC) | Default AYC venue | Medium | Liquidity limit is unobservable. Admission rule for an ERC-4626 venue: a share unit worth at most one raw USDC at listing (`Deploy.resolveAycVenue` checks `previewDeposit(1e6) >= 1e6`), no deposit or withdrawal fee, and total assets far above the exposure cap. Prime has 1e12 virtual shares. |
| Sky PSM3 and sUSDS | Second AYC venue | Medium | Finite inventory. Can refuse large deposits. Not ERC-4626, so the share-unit check does not apply. PSM3 rounds to 6 decimals, so the position acts like a share unit worth above one raw USDC (the rate reads 1.108 at the test fork block). The two-unit deposit bound holds while the rate stays under 2. A donation does not move the sUSDS price. |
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
| NatSpec | The core, lens, vault, governance, oracle and AYC have interfaces with NatSpec. `VifiKeeper`, `ViFiFactory` and the hooks have none (issue #221). A scan of the 406 external and public function declarations in `src/`, interfaces included, finds 10 with no NatSpec. Two need it: `SplitLeg.mint` and `burn`. The others are `vpAMMHook.getHookPermissions` and the small interfaces declared inline in `MetaVifi.sol` and `VifiUSDC.sol`. |
| Compiler warnings | 11: three in `src/`, three in `script/` (out of scope), five in vendored code (below). |
| Assembly, `unchecked`, `public` | One memory-safe assembly block (`OracleZk.sol` line 132). No `unchecked`. Seven public non-view functions: six override inherited ones, and `VifiUSDC.rollOpenEpoch` is called internally. |
| CEI and reentrancy review of the direct doors | Done as a plan on the branch `docs/reentrancy-cei-plan` (issue #56, section 8). It found no exploitable bug, and it is not a guarantee. Two paths are tested with a hostile rwaFiat token. The FREI-PI pattern is a rule in `AGENTS.md`. |
| Deploy scripts, areas of uncertainty | Deploy scripts are out of scope by decision (section 5, issue #313). The checklist lists them as bare minimum, so the team tells the auditors in writing that this is an exception. The team names no areas of uncertainty. |
| Spellcheck, outside sanity check | `codespell` finds no typo in `src/`, `docs/` and the READMEs (`.codespellrc` lists the identifiers and British spellings it skips). It is not a CI step. ZerodriftSec did a paid audit, and Cyfrin is next (section 11). |

Tool results on 2026-10-27 at the audit commit `ba7913f` (Foundry `1.8.1`).

| Tool | Result |
|------|--------|
| `forge build --force --skip 'test/**' --sizes` | Passes in 44 s with 11 solc warnings. In `src/`: `math/ssAMMMath.sol:25` (shadowing), `lib/AycLib.sol:376` (a name used twice) and `lib/WaterfallLib.sol:94` (can be `view`). In `script/helpers/Deploy.sol` (out of scope): lines 563, 852, 1316. Five are in vendored code. |
| `forge lint --only-lint=unsafe-typecast src` (the CI step) | 4 warnings, exit code 0: `uint64(block.timestamp)` at `VifiUSDC.sol:170`, `:376` and `VifiUSDCStorage.sol:180`, `:184`. The step passes no `--deny`, so it never fails. |
| Forge's built-in lint during the build | `src/`: 173 warnings and 249 notes. The largest warning groups: `unused-return` (29), `require-revert-in-loop` (26), `block-timestamp` (22), `reentrancy-events` (18). `forge fmt --check` and the event-surface and layout checks pass. |
| `codespell` (2.4.1) | No typo in `src/`, `docs/` and the READMEs. |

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
| Bug bounty, monitoring | No bug bounty (the protocol is pre-launch). Monitoring is not configured, except the nightly AYC venue gas check described below. |
| Suggested monitoring targets | `OracleGate.isStale`, a pending print past its deadline that no `poke` has committed (`OracleGate.isPending` with the deadline in `currencyState`), pause events, scheduled and executed Curator operations, role grants, `AdapterUnreadable`, `AdapterCapStepped` and `AdapterGasCapsRaised` events, `VenueCannotPay` and `FrictionExceedsFloat` reverts, termination declarations, and the nightly AYC venue gas check (`test/AYCGasMonitor.t.sol`, run by the post-build step of `buildspecs/nightly.yml` against the latest Base block). The check measures the cold callee-frame gas of `valuationInUSDC`, `priceUpdatedAt`, `withdrawableNow` and `principal` against each listed venue's read cap, and of `withdrawExact` at a small, a near-full and a full pull against its withdrawal cap, and logs each ratio. It warns at 60% of a cap and fails above 75%, so the Curator can raise the cap before the venue reads as silent. An `AdapterUnreadable` event for an honest venue and a `VenueCannotPay` revert are alerts of their own, whatever the check says. The check covers the two launch venues only; a venue added later needs its own entry |
| Incident response team | The protocol team. |

## 15. Open Items Before the Audit

Each row links the issue that tracks it. The PR that closes the issue removes the row.

| Priority | Item | Issue |
|----------|------|-------|
| Medium | Merge the reentrancy and CEI plan from the branch `docs/reentrancy-cei-plan`, and write the hostile-token tests that it lists as still to do | issue #56 |
| Before mainnet deploy | Create the mainnet Safes and set the role holders and delays: the Admin, the Owner, the Curator delay and the grant delay (section 6) | issue #307 |
| Medium | Fix the three compiler warnings in `src/`. Make the `forge lint` CI step able to fail: fix the four casts, then pass `--deny warnings` (section 12) | issue #309 |
| Medium | Add NatSpec to `SplitLeg.mint` and `burn` (section 12), and decide on interfaces for `VifiKeeper` and `ViFiFactory` | issue #311, issue #221 |
| Low | Act on the Slither findings that need a change to `src/` (section 12) | issue #322 |
