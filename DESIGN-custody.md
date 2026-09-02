# Custody, books and routing — the v4-only shape

*Supersedes parts of [`DESIGN.md`](DESIGN.md) and [`DESIGN-createCurrency.md`](DESIGN-createCurrency.md).
Decisions continue at D19.*

## Why

Milestone 1 rented five protocols and put both books in different venues: the vpAMM on
Uniswap v4, the ssAMM on Curve stableswap-ng. That was the cheapest way to get a stable
curve without writing one, and it worked — but it left the protocol with two venues, two
integration surfaces, and no single path a swap could take from USDC to fiat. Task 6 of
`PLAN-M2a` carried D19 out: Curve's factory and pool left the rented set, leaving four
protocols rented — v4, Yearn, Sky PSM3 and Chainlink.

The user's direction closes that: **every pool is a Uniswap v4 pool**, which makes a single
router possible, and makes the swap path expressible as three hops through one venue. The
cost is that v4 has no native stableswap, so the ssAMM curve becomes ours to write.

Two further corrections arrive with it. `A_U` stops being an idle USDC balance and becomes
USDC deployed into yield venues. And `vifiUSDC` stops valuing the whole protocol and values
only the L-book — which is what it actually has a claim on.

## Decisions

| # | Decision | Why |
|---|---|---|
| D19 | The ssAMM moves from **Curve stableswap-ng to a Uniswap v4 pool** with a hook we write | One venue for every pool is what makes a single router possible. Curve's pool is a separate venue with its own LP token, its own accounting, and no path into a v4 swap route |
| D20 | The ssAMM hook is **built in the POC**, not lifted from `univifi` and not rented | User's call. `univifi`'s `SSAMMHook` exists and is canon-validated, but the POC's purpose is to measure what ViFi must own, and a lifted hook measured as owned surface tells us nothing a fresh one doesn't |
| D21 | The **vpAMM** position is minted through v4's `PositionManager` (ERC-721), held by `MetaVifi`. The **ssAMM has no tick position at all** | Verified on-chain at `0x7C5f…9bDc`: `"Uniswap v4 Positions NFT"`, `supportsInterface(0x80ac58cd) == true` — a rentable position wrapper already in `Addresses.sol`. This replaces notes 6/7's ERC-4626 vaults, which could not have conformed: 4626 describes one asset, an LP position is two. The asymmetry is forced by D20: a custom-curve hook prices against **its own reserves**, so the G-book's liquidity sits in the hook, not in v4's tick structure. `univifi`'s `SSAMMHook` is built this way, and any stableswap-on-v4 must be |
| D22 | The Issuer's G-book claim is a **share ledger on the hook** (`S_G`), not a token | The corollary of D21 — with the reserves inside the hook and no LP token to hand over, the Issuer's claim has to be recorded where the reserves are. **This reverses D13**, which kept the ledger out by deriving `W_F` rather than storing it. Derivation was correct while the Issuer held Curve LP directly; it is not available once the hook custodies the pair |
| D23 | `A_U` = USDC **deployed into AYC venues**, not an idle balance | Idle USDC earns nothing and misstates what the float is worth. The venue is sUSDS via Sky's PSM3, both already rented and already in `Addresses.sol` |
| D24 | Every AYC venue must support **immediate 4626 withdrawal** | A swap settles in one transaction. A venue that queues redemption cannot pay a `recombine`, so async venues are out of scope regardless of yield |
| D25 | `vifiUSDC` stays a **4626 float vault (Yearn)**; ERC-7540 is declined | User's call, deliberately diverging from the note that asked for 7540. Renting Yearn's vault is what keeps the rent-don't-build thesis measurable; an async vault is the one component nobody deploys for us |
| D26 | Valuation splits: **`navL()` feeds `vifiUSDC`**, the G-book is valued separately | `vifiUSDC` is the LP claim, and LPs own the L-book. Summing both books into one `nav()` credits LP shares with value that belongs to Guarantors |
| D27 | `MetaVifi` owns **split and recombine**; the router owns **swaps** | Split mints RT and FT against `O_R` and takes custody of the USDC; that is a custody action. Chaining two pool swaps is not, and does not belong in the contract holding the money |
| D28 | The hook implements **`IHooks` directly**; there is no `BaseHook` in the vendored `v4-periphery` | Checked: `lib/v4-periphery/src/hooks/` contains only `permissionedPools`. A hook's permissions are encoded in its **address bits**, so deployment needs CREATE2 mining — `lib/v4-periphery/test/shared/HookMiner.sol` is vendored and is the test-side tool for it |
| D29 | The router extends **`v4-periphery`'s abstract `V4Router`** | `lib/v4-periphery/src/V4Router.sol` already carries the swap plumbing, delta resolution and action decoding. Hand-rolling that is owned surface for nothing |
| D30 | **One hook serves every currency**, keyed by `PoolId` | A hook's permissions live in its address bits, so each instance needs a mined CREATE2 salt — which a contract cannot do at runtime. A per-currency hook would make `createCurrency` undeployable without an off-chain mining step per call. The singleton is mined once, passed to `ViFiFactory` as an immutable, and holds `reserves[poolId]`, `A[poolId]` and `shares[poolId][account]` |

## The shape

Per currency, two Uniswap v4 pools and one fiat token:

```
vpAMM   RT/FT      vanilla full-range          the L-book    claimants: vifiUSDC holders
ssAMM   FT/fiat    our stableswap hook         the G-book    claimant:  the Issuer
                   A^ss = 100, f^ss = 0
```

The vpAMM position is an ERC-721 minted through `PositionManager` and held by `MetaVifi`.
The ssAMM has no tick position: the hook holds the FT/fiat reserves and records `S_G`, the
Issuer's share of them.

## The swap path

```
USDC → fiat     MetaVifi.split(USDC) → RT + FT     custody: USDC → AYC
                router: RT → FT   on the vpAMM
                router: FT → fiat on the ssAMM

fiat → USDC     router: fiat → FT on the ssAMM
                router: FT → RT  on the vpAMM
                MetaVifi.recombine(RT + FT) → USDC  custody: AYC → USDC (exact)
```

Split deposits the exact USDC into the AYC venue; recombine withdraws the exact USDC back.
Both directions therefore move the venue balance, which is what makes D24 binding.

## Valuation

```
A_U      = the AYC adapter's realizable USDC value
navL()   = A_U + Σ over currencies of the vpAMM position's USDC value   → vifiUSDC
navG(id) = the hook's reserves valued in USDC                           → owed to the Issuer
```

`MetaVifiFloatStrategy._harvestAndReport` returns `navL()`, not `nav()`.

## Milestones

Each is independently testable and lands on its own.

| M | Deliverable | Retires |
|---|---|---|
| **M2a** | The stableswap hook with its own reserves and `S_G` ledger; `createCurrency` opening the ssAMM as a v4 pool; `seedCurrency` depositing into the hook | Curve: `_openSsamm`, `ICurvePool`, `ICurveNGFactory`; D13's derivation |
| **M2b** | The vpAMM position minted via `PositionManager` | Direct `PoolManager.unlock` minting |
| **M2c** | The AYC adapter, `A_U` redefined, `navL()`/`navG()` split | `nav()`'s single sum |
| **M2d** | The router, both directions | — |

## What survives untouched

`GenesisMath` — it is pure and asset-blind, and Definition 10 does not change because the
venue did. Its three refusals (`ZeroPremium`, `ZeroPoolLeg`, `Infeasible`) stand. `FT`, `RT`,
`ChainlinkRateSource`, `Addresses`, the currency registry and its id-taking views
(`pR`/`rho`/`dMark`/`oR`), and `MetaVifi.split`.

`nav()` enumerating the registry (commit `9ed835e`) survives in shape — M2c changes what it
sums, not that it sums.

## What this does not do

- No ERC-7540. Redemption stays synchronous, so the delay rule and the recall ladder are out.
- No G-book claim transfer. `S_G` is a balance on the hook, not a token; the Issuer cannot sell it.
- No multi-venue AYC. One adapter, sUSDS via PSM3. Morpho and the rest are a later ladder.
- No exit quadratic, no fees. `f^ss = 0` and the vpAMM's fee tier is whatever the currency
  registers; neither book accrues to a pot.
- The hook implements a stableswap curve, not canon's full PFP mechanics.
