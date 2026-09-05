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
| D26a | `navL()` = `A_U + Σ [ V_P(id) + V_F(Z_F) + V_R(Z_R) ]`. **`W_F` and the whole G-book are excluded.** Landed M2b | Canon's `NAV_LP` (`core-maths.md:660`) is `Q_U + C_U + H_U + V_P + V_F(Z_F) + V_R(Z_R)`. Here `Q_U = 0` (no fees), `H_U = 0` (no hub), and `C_U = ζ·Δ^gen_U` never leaves `aU` so it is already counted as float. `V_F(W_F)` is `NAV_U`, the circulating-currency liability, and `S_G` is the hook's own ledger — neither is vault equity |
| D26b | **`V_R(Z_R)` is booked, marked `ρ/D`, never at par.** Landed M2b | Prop 9's exhaustiveness rests on `S_R = X_R + Z_R` with `Z_R` **directly in `NAV_LP`** (`:673`); Prop 8's identity fails by exactly `V_R(Z_R)` without it (`:667`). Decisive on its own: a balanced push moves protocol-owned R from the parked book into the pool at live `ρ`, so excluding `Z_R` while including `V_R(X_R)` would mint NAV out of a location change and let an allocator move the share price by shuffling inventory. Par would double-count against `Z_F`, since the pair realizes par exactly: `V_R(z) + V_F(z·P_R) = z`. **Measured:** a 10,000 USDC mint raises `navL` by exactly 10,000.000000; the fiat leg alone reaches 9,523.809523 and the missing 476.190477 is this term |
| D26c | **`split` mints into the parked layer and is router-gated.** Landed M2b | It previously minted both legs to a caller-chosen address, so users held R — a third R location canon's partition has no term for, which falsified Prop 9 as written. Canon: R lives in exactly two places, both protocol-internal, and *"mint and exercise touch only the parked layer"* (`:87`). The incoming USDC now books to a per-currency escrow `sU`, not `aU`: `aU` bounds `maxDraw`, and the parked pair marks at par, so crediting `aU` too would double-count. `aU + Σ sU == usdc.balanceOf(core)` holds exactly |
| D21a | D21's rationale is **narrowed, and its cost was mispredicted.** Landed M2b | D21 was decided against *building two ERC-4626 vaults*, where renting won; against the direct custody that already existed it did not, and the user reaffirmed it after being shown that. I recorded it as a cost to be measured. **Measured across Tasks 5+6 it is a small saving:** `MetaVifi` 697/262 → 712/250 and `ViFiFactory` +1 code line, so **net −11 code lines** (+17 raw, which is prose). Paying `PositionManager` its exact computed cost avoids a nested unlock, which is what made `unlockCallback`, `_settle` and `MintParams` deletable. Had the migration over-funded and swept, the callback would have survived and the prediction would have held |
| D23a | **D23 as written was wrong and is corrected.** `A_U` does **not** become "USDC deployed into AYC venues" — it stays the allocatable-float *ledger*, and AYC is how the assets backing every bucket are held. Landed M2c | Canon `:91`: `A_U` is *"the singleton's allocatable float — undeployed USD, the only pot vifiUSDC redemptions draw on"*. Canon `:89`: *"buckets are accounting, not earmarked assets: the asset side is a pooled mix of USDC and approved yielding collateral (AYC), and each bucket's backing is a pro-rata claim on that pool."* D23 conflated a bucket with its backing. The intent — idle dollars earn — is unchanged; `maxDraw` therefore still bounds by the ledger, never by the idle balance |
| D31 | The backing invariant is **`M_U = A_U + Σ sU ≤ value(USDC) + value(AYC)`**. Landed M2c | Canon's own singleton row (`:154`). It generalises the equality M2b asserted: once assets earn, the asset side may **exceed** the buckets, and the inequality is the direction that must hold — buckets above backing is the protocol owing more than it holds. **PSM3 floors twice on a round trip**, so a deployment realizes marginally less than it sends and the bound fails by exactly that unless booked; `A_U` absorbs it, being the first stage of canon's impairment waterfall (§5.5), and refuses rather than reaching into a currency's escrow. Measured: 1 raw unit on a 25,000e6 deposit, 1 on a 4,000e6 withdrawal |
| D32 | **Yield is recognized into `A_U`.** Positive branch only; `y < 0` fails closed. Landed M2c | Canon §5.5 (`:425`): recognized yield lands as headroom, `S_U' = S_U + y`, hence `C_U' = C_U + y` — and it is `C_U` that sits in `NAV_LP`. **An earlier draft of this decision said `sU`; that was wrong.** `navL()` does not read `sU`, so the yield would have been recognized into a number nobody values. This POC never separated `C_U` out — `GenesisMath` computes `g.cU` and no consumer reads it, because `registerCurrency` draws only `(1-ζ)·provision` and the buffer stays behind in `aU` — so the float **is** this protocol's convergence purse. Canon's `∝ E_U` cross-VFE split has nothing to apportion here for the same reason. Exactly the inverse of D31's friction booking: one bucket, opposite signs |
| D33 | The AYC surface is **shaped for more than one venue** before a second one exists: the recognition watermark is keyed by venue, the valuation carries a plausibility ceiling over a tracked cost basis, and `isSynchronous()` makes D24 queryable. Landed M2c | Adopted from `univifi`'s `BaseAYCAdapter`/`AycLib` without lifting them (D20). The keying is a **correctness** matter, not a refactor: with one aggregate watermark a gain in one venue nets against an impairment in another, `markYield` never reaches its `y < 0` branch, and D32's refusal is bypassed by arithmetic rather than by a decision. The ceiling closes a real vector — `valuationInUSDC` is the one balance-fed mark in the system, and must be, so anyone may donate sUSDS to inflate it; measured unclamped, a 100× donation reports 999,999.999925 against a 10,000 basis. Deferred until a second venue is admitted: `_tryVal`'s try/catch isolation (with one venue a revert simply means the venue is down), per-adapter caps and haircuts, Curator admission, `nonReentrant`. `maxGainBps` is a constructor immutable here because this POC has no Curator; in `univifi` it is one of several per-source parameters fixed at admission |
| D34 | **ERC-5115 (Standardized Yield) evaluated as an AYC surface and declined.** The adapter seam stays; an SY-speaking adapter *variant* is the right shape if a rentable SY ever appears | Three findings, each verified rather than inferred. (i) **Nothing to rent on Base** — Pendle lists 5 active Base markets (`Morpho cbBTC/USDC`, `apxUSD`, `sKAITO`, `yoETH`, `yoUSD`); no sUSDS. (ii) **Mainnet's `SY-sUSDS` (`0xbe3d…8ba7`) would not help**: probed live, its accepted set is {DAI, USDS, sUSDS} and `isValidTokenIn(USDC) == false`, so it sits *behind* PSM3 rather than replacing it — strictly more hops. (iii) **The standard has no exact-output redemption**: `redeem(receiver, amountSharesToRedeem, tokenOut, minTokenOut, …)` is exact-shares-in, so D24's exact-USDC withdrawal would need inverting `previewRedeem` and over-redeeming, reintroducing the rounding `withdrawExact` avoids. ERC-4626's `withdraw(assets)` is a better fit than 5115 here. No OZ base exists (5.6.1 ships `ERC4626`/`ERC20Wrapper`, nothing SY) and the EIP is still Draft. `univifi` already has the right layering: its `SYAdapter` *ingests* SY tokens behind the AYC seam rather than making SY the core's interface |
| D35 | `SSAMMHook` is to be **rebased on OpenZeppelin's `uniswap-hooks` `BaseCustomCurve`**, after M2d | A custom curve on v4 still requires a hook — `beforeSwapReturnDelta`'s early return is the whole mechanism — so this changes who writes the *base*, not whether there is one. `univifi`'s SSAMMHook already extends it and measures **370/225** against our hand-rolled **652/328**, while *also* carrying PFP machinery we lack, so like-for-like the saving exceeds ~100 code lines. That matters because the thesis ratio has moved only one way (5x → 3.3x → 3.1x) and every milestone so far bought canon fidelity with owned lines; this is the first change identified that gives some back. Caveats, all manageable: OZ marks the library experimental and it ships no fee or salt mechanism — we need neither, since `f^ss = 0` and we already mine with `HookMiner` — and the rewrite touches a hook that took three fix rounds to get right, so the existing suite (D non-decreasing on four arms, rounding provably protocol-side, every failure mode named) is the acceptance test. Deferred behind M2d at the user's direction |
| D36 | Two hardening items taken **independently** of D35: a `MINIMUM_LIQUIDITY` burn on the ssAMM's first deposit, and the competing-`PoolKey` trust assumption written down | Neither depends on the base. The burn is cheap insurance against the pool being emptied to a re-initializable state; our ledger-based reserves already defeat the donation half of that attack, but the re-init half is unguarded. The trust assumption is unavoidable and therefore worth stating: anyone may initialize a rival `PoolKey` over the same pair with a different hook or none, and no hook can prevent it. **Not applicable:** the imbalanced-deposit fee Curve charges — that guard exists to stop fee *avoidance*, and at `f^ss = 0` there is no fee to avoid; M2a measured that skew penalises the depositor (5000 bps balanced → 9998 bps at extreme skew) rather than rewarding them |
| D27a | **D27's split of duties is refined, not reversed: `MetaVifi` owns the OPERATION, the router owns the MECHANISM.** `expansion` and `contraction` live on custody and keep the ledgers authoritative; each delegates its vpAMM leg to the bound router synchronously and books the result. Landed M2d | D27 was written before M2b and read as "custody never swaps", which is too strong in one direction and too weak in the other. Too strong: M2b **deleted** `unlockCallback` and `_settle` when `PositionManager` took over minting, so `MetaVifi` cannot reach `poolManager.swap` at all, and re-adding the unlock machinery would partially undo D21a's measured −11 lines. Too weak: canon's invariant is that R must never **rest** anywhere but `X_R` or `Z_R` and must never reach a **user** (`:87`, `:150`) — a protocol-bound router holding R transiently inside one atomic call violates neither, since mid-operation inconsistency is already normal under v4's own lock. What canon does forbid is the ledgers moving without custody's knowledge, which is why the parked marks are decremented and credited from what the swap **actually returned**, and why `S_R = X_R + Z_R` is re-asserted over real balances at the end of custody's own call |
| D29a | **D29 is retracted: the router CANNOT extend `V4Router`, and the reason is a measured build failure rather than a preference.** It is hand-rolled on `IPoolManager.unlock` instead. Landed M2d | Two independent walls, both verified rather than argued. (1) **The vendored submodules are a version mismatch.** `v4-periphery/src/V4Router.sol` imports `@uniswap/v4-core/src/types/PoolOperation.sol`, which does not exist in the pinned `lib/v4-core` — `SwapParams` is still a member of `IPoolManager` here (`lib/v4-core/src/interfaces/IPoolManager.sol:146`). `forge build` fails at import resolution, and so would `BaseActionsRouter` and `DeltaResolver` beneath it. (2) **Pragmas.** `V4Router` pins `0.8.26` exactly while every first-party file pins `0.8.30`, so even a matched v4-core would force the router off the house pin. Interfaces and libraries are unaffected and stay rented — `IPositionManager` and `Actions` are already imported by `MetaVifi`; it is only v4-periphery's base *contracts* that are unreachable, which is what the main repo's convention independently assumes. **The rent was small anyway:** `V4Router` exists to decode arbitrary multi-hop routes from calldata (`PathKey`, `CalldataDecoder`, `BipsLibrary`, the `Actions` switch), and ViFi has exactly two fixed one-hop routes. This is an honest negative result for the rent-don't-build thesis and is counted as owned surface |
| D37 | **Canon's Remark 4 swap-back recovery is NOT implemented; `contraction` reverts `ExerciseShortfall` instead. Measured, not assumed, and recorded as a known limitation.** Landed M2d | Canon `:371` prescribes: bound the F→R leg with `minOut`, redeem the R needed, **swap the excess R back** through the safe R→F direction, dust to `Z_F`. We compute `Delta^opt_R` and buy it exact-out, so a split that does not close reverts rather than recovering. The guard itself is canon-verbatim (`:346`) and genuinely reachable — but **not at any depth a real exit can reach.** Measured on the pinned fork: at the standard `provision = 100_000e6`, `ExerciseShortfall` is **unreachable** across a sweep of `exitF` from `1e19` to `1.7e38`; above `1.8e38` v4 hits `SafeCastOverflow` first, so no window exists anywhere in between. At the pathological `provision = 1e6` the band opens at `exitF = 989_058_414_613_317_188_478` — **7.066× that currency's entire circulating `W_F`** and 29.68× `Y_F`. That is the decisive number rather than the 9.8% shortfall: **no exit can commit more fiat than exists**, so the band sits beyond any reachable state. The band also closes sharply rather than gradually — `provision = 1e8` already shows none under the same funding ceiling that finds one at `1e6`, so it is gone within ~2 orders of magnitude of provision. Implementing Remark 4 would be real owned surface bought against an unreachable state, which would distort the very measurement this POC exists to make. Revisit if a currency is ever provisioned near `1e6` |
| D38 | **The round trip is closed, and it does not drain the protocol.** `usdcToFiat` / `fiatToUsdc` are permissionless; everything beneath them is gated. Landed M2d | The milestone's deliverable, and the claim that matters is not that the user gets their money back but that the **vault does not pay for it**. Measured on the pinned fork: 500 USDC → 699,327.775448 cNGN → 499.999999 USDC, a **1-raw-unit** loss ($0.000001, 2e-9 of principal) with both pools fee-free, so the loss is rounding and curve convexity rather than fees — while **`navL()` moves by exactly zero**, on a single trip and cumulatively over ten. Mid-route `navL` dips 9,625,268 and recovers it exactly; that dip is `navL` correctly refusing to count circulating FT as vault equity (`NAV_U`, D26a), not a leak. The ssAMM residue accrues **into** the Guarantor book (r1 +8.5e-6 FT over ten trips), which is protocol-favourable. Two structural notes for whoever changes this next. The zero-drift property is now pinned by `test_roundTrip_doesNotDrainTheProtocol`, and it has a **known resolution limit**: `navL` floors every mark to 6 dp, so a `Z_F` error below ~1e12 wei is invisible to it by construction — a 1e13-wei error does fail it, a 1-wei error does not. And value stranded on the router is caught by `holdNothingAtRest` **alone**; the other route tests pass, so that one test carries the whole value-conservation guarantee of the route layer |
| D39 | **`split` is retired and `_burn` extracted; the `Z_R` marking convention is kept pinned by a test harness, deliberately.** User's call. Landed post-M2d | `split` became dead production surface once `expansion` superseded it — its only remaining callers were test fixtures. Removing it is not a pure deletion, because of what `Z_R` then looks like in production: `zR` is written in exactly three places, and after the removal **no public entry point leaves a material `Z_R` behind.** Genesis sets a permanent residue (`c.zR = g.xR - rtPooled`, the wei v4's settlement declined — 21,854 at the fixture's construction), which marks to ~10,927 and then **floors to zero** against `navL`'s 6 dp truncation; `_mint` credits `zR` and `expansion` debits exactly what it added, so its own is transient. The convention nonetheless stays load-bearing — Prop 8's identity fails by exactly `V_R(Z_R)` (`:667`) and Prop 9's exhaustiveness rests on it (`:673`) — and it governs the mid-flight state inside `expansion`, where `zR` is briefly large. So `_mint` is kept reachable through `MetaVifiHarness.exposed_mint`, a wrapper over real production code (the pattern `CLAUDE.md` endorses for internals), **not** a fabricated state. **Measured:** mutating `_marks` to book `Z_R` at par fails three tests — the two migrated mint tests by **9,523.809523** each, and `test_roundTrip_doesNotDrainTheProtocol` by **1 raw unit**. That third guard is incidental and fragile: the round trip legitimately loses one raw unit to rounding, so widening its tolerance by a single unit — a plausible future edit — would retire it silently. The harness is what makes the property falsifiable by five orders of magnitude rather than by one. Do not delete it as redundant. Two things deliberately NOT done: weakening the test to match the smaller production footprint, and dropping `V_R(Z_R)` from `navL` on the grounds that it now floors away — the term is load-bearing regardless of magnitude |
| D40 | **`A^ss = 1_000` and the round-trip fixture seeds at `PROVISION = 1_800_000e6`. Both are user decisions; what follows is the measurement they should be read against.** Landed post-M2d | `DESIGN.md`'s genesis-era open question — *"what `A` does the FT/cNGN pair want? A measurement, not a choice, and `A` only shows itself once the pool is traded against"* — is now answerable, because M2d supplied the first trades. **Raising `A` from 100 to 1_000 is a genuine trade, not a free win.** Execution near parity improves (500 USDC: 699,327.78 → 699,484.57 cNGN, +0.022%; 10,000 USDC: 13,274,564 → 13,716,826, **+3.33%**) while the practical ceiling *halves* (~200,000 → ~100,000 USDC against the old seed). That is amplification doing exactly what it is for: flatter near parity, steeper away from it, so `SsammMath` stops converging sooner under extreme skew. **The ceiling is the SEED's, not the curve's** — this is the more useful finding. Output saturates at the fiat reserve regardless of `A`: against the old ~$10,500-a-side seed a 100,000 USDC trade returned barely more than a 50,000 one, because both drained ~96% of it. Raising `PROVISION` 100_000e6 → 1_800_000e6 (18x) moves the seed to **251,939,534.511717 a side** (~$189,000, read off `hook.reserves`) and the bisected ceiling from ~100,000 to **7,519,531 USDC prices / 7,539,062 refuses** — roughly **75x ceiling for 18x seed**. `A` shifts that line; it does not set it. **Unchanged by either:** the round-trip loss stays at exactly 1 raw USDC unit on 500 round-tripped, and `navL` drift stays at zero — so D38's result is not disturbed. `SsammHook.t.sol` deliberately keeps its own `A = 100` / `A = 10` vectors: those are curve-characterization points with expected values independently derived by `test/differential/ssamm_math.py`, testing the math rather than the protocol's parameter choice. Only `Route.t.sol` carries the 1.8M seed; the other suites stay at `100_000e6`, where their assertions were sized |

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
navL()   = A_U + Σ over currencies of [ V_R(X_R) + V_F(Y_F) + V_F(Z_F) + V_R(Z_R) ]  → vifiUSDC
navG(id) = the hook's reserves valued in USDC                                        → owed to the Issuer
```

`MetaVifiFloatStrategy._harvestAndReport` returns `navL()`, not `nav()`.

**`navL()` is the position AND both parked books**, not the position alone. That is canon's
`NAV_LP` (`core-maths.md:660`) with this POC's zero terms dropped: `Q_U = 0` (no fees),
`H_U = 0` (no hub), and `C_U = ζ·Δ^gen_U` never leaves `A_U`, so it is already counted as
float. `V_R(X_R) + V_F(Y_F)` is the position; `V_F(Z_F) + V_R(Z_R)` is the parked layer
`split` mints into, and it is protocol-owned equity that nobody outside has a claim on.

`V_R(Z_R)` is in it for a reason worth stating once: Proposition 9's exhaustiveness rests on
`S_R = X_R + Z_R` with `X_R` inside `V_P` and `Z_R` directly in `NAV_LP` (`:673`), and a
balanced push moves protocol-owned R from the parked book into the pool at the live `ρ` —
so a `navL()` booking `V_R(X_R)` but not `V_R(Z_R)` would mint value out of a location
change and let an allocator move the vault's share price by shuffling inventory. It is
marked at `ρ/D`, never at par: a parked R needs commensurate fiat at `P_R` to be exercised,
and the pair realizes par exactly, `V_R(z) + V_F(z·P_R) = z`.

Out of `navL()`: `V_F(W_F)`, which is canon's `NAV_U` — circulating currency is a liability
to its holder, not LP equity — and the whole G-book, which is `S_G` on the hook and the
Issuer's.

## Milestones

Each is independently testable and lands on its own.

| M | Deliverable | Retires |
|---|---|---|
| **M2a** | The stableswap hook with its own reserves and `S_G` ledger; `createCurrency` opening the ssAMM as a v4 pool; `seedCurrency` depositing into the hook | Curve: `_openSsamm`, `ICurvePool`, `ICurveNGFactory`; D13's derivation |
| **M2b** | The vpAMM position minted via `PositionManager`; `nav()` becomes `navL()` and books the L-book alone | Direct `PoolManager.unlock` minting; `nav()`'s undifferentiated sum |
| **M2c** | The AYC adapter, `A_U` redefined, `navG()` | The idle-balance `A_U` |
| **M2d** | The router, both directions | — |

## What survives untouched

`GenesisMath` — it is pure and asset-blind, and Definition 10 does not change because the
venue did. Its three refusals (`ZeroPremium`, `ZeroPoolLeg`, `Infeasible`) stand. `FT`, `RT`,
`ChainlinkRateSource`, `Addresses`, the currency registry and its id-taking views
(`pR`/`rho`/`dMark`/`oR`), and `MetaVifi.split`.

`nav()` enumerating the registry (commit `9ed835e`) survives in shape — M2b Task 4 changed
what it sums and what it is called, not that it sums. M2c still owes `navG()` and the
redefinition of `A_U`.

## What this does not do

- No ERC-7540. Redemption stays synchronous, so the delay rule and the recall ladder are out.
- No G-book claim transfer. `S_G` is a balance on the hook, not a token; the Issuer cannot sell it.
- No multi-venue AYC. One adapter, sUSDS via PSM3. Morpho and the rest are a later ladder.
- No exit quadratic, no fees. `f^ss = 0` and the vpAMM's fee tier is whatever the currency
  registers; neither book accrues to a pot.
- The hook implements a stableswap curve, not canon's full PFP mechanics.
