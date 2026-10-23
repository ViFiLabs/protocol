# createCurrency — canon-derived genesis

> Design spec. Status: **built**. Later decisions replace parts of it: D116 in
> `DESIGN-varq-v4-surface.md` replaces `seedCurrency`, and D19 in `DESIGN-custody.md` replaces
> the Curve pool. Amends `DESIGN.md`, which
> records what milestone 1 actually built; this records what replaces its genesis.

## Why

Picking apart the M1 architecture surfaced a genuine conflict with canon, not doc drift.

Canon fixes genesis exactly. **CM §5.8, Definition 10** gives three degrees of freedom — the
provision `Δ^gen_U`, the declared parallel premium `I_R`, the buffer fraction `ζ` — plus the
Issuer share `ι` (canonically `0.1`). Everything else follows, and the pool seed is

```
Y_F = I_R · X_R        so  ρ = Y_F/X_R = I_R
```

because, in canon's words, *"the pool opens at the parallel-market price"*, giving
`D = P_R + ρ = O_R + I_R = FMR`.

Milestone 1 seeds at `O_R` instead: `Core.seedVpamm` mints `ftLeg = wad·O_R` against
`rtLeg = wad`, so `ρ = O_R`. The POC has no `I_R` at all — no premium, no `FMR`, no `ζ`, no
`ι` anywhere in `src/` or `DESIGN.md`. Read back in canon's variables, M1's genesis implies:

| | |
|---|---|
| implied `I_R` | 1,333.01 — a premium equal to the official rate |
| implied `FMR` | 2,666.03 = **2.00 × O_R** |
| feasibility ceiling (Prop 7 iii, `ι=0.1`, `ζ=0.5`) | 2,221.69 |
| `Z_F` | **−26,660,268 → infeasible** |

Canon's Remark 6 names that state directly: *"a premium so large that the parallel market
values the currency at less than half its official rate is a currency genesis rightly
refuses."* M1's genesis is a state canon refuses, and its invariant I passes *because* of the
defect — it asserts `ρ ≈ O_R` under the label `P_R = O_R`.

Three consequences, all corrected here: invariant I asserts the wrong quantity; `dMark()`
returns `2·O_R` rather than `FMR`; and the M1 justification that `P_R` and `ρ` "coincide at
genesis because there is no `Z_R`" is false — canon has `Z_R = 0` at genesis too, and they
still differ. They coincided only because of the seeding defect.

## Decisions

Continuing `DESIGN.md`'s numbering.

| # | Decision | Rationale |
|---|---|---|
| D13 | Implement Definition 10's **pricing and feasibility**, not its ledger | The derived quantities size both seeds and gate the construction, but `W_F`/`Z_F`/`C_U` are not booked as core storage. The ledger is exactly the bespoke accounting no external protocol provides, and the POC's thesis is how little of that we own |
| D14 | `MetaVifi` becomes a **registry**: one deployment, N currencies | Canon's shape — the singleton runs every VFE's two pools, and `Valuations.nav` enumerates `s.currencyIds` |
| D15 | Split on the **actor boundary**: `createCurrency` (protocol) and `seedCurrency` (Issuer) | Genesis has two funders. The vpAMM leg is the provision, arriving through the float (`NAV_LP = (1-ι)Δ^gen_U` is vault equity); the ssAMM leg is *"the Issuer's 10% leg … their genesis `W_F` paired 1:1 with their rwaFiat"* (§5.7). Atomic creation would require the Issuer's rwaFiat approval in the registering transaction |
| D16 | Construction moves to a separate **`ViFiFactory`**; `MetaVifi` keeps custody | Deploying tokens and calling an external factory has no custody implication and does not belong beside the code holding the money. It also keeps one-shot setup code out of a singleton that must stay under EIP-170 |
| D17 | `ι = 0.1` fixed; `A^ss = 100`; `f^ss = 0` | `ι` is canon's canonical value. `A^ss` and `f^ss` are registration-fixed per §5.7; 100 is a registration choice, not a divergence — canon's 1000 is the default it carries, not a requirement |
| D18 | The single-currency surface is **wiped**, not adapted | Every currency-scoped field moves into the registry entry; the construction entry points are deleted rather than parameterised |

## The construction

`GenesisMath` implements Definition 10 as pure functions. Given `(Δ^gen_U, O_R, I_R, ζ)` and
the constant `ι = 0.1`:

```
X_R = (1-ζ)·Δ^gen_U            S_R = X_R,  Z_R = 0
F_0 = (1-ζ)·Δ^gen_U·O_R        fiat mints at O_R against the R count
Y_F = I_R·X_R                  the pool opens at the parallel price
W_F = ι·Δ^gen_U·(O_R + I_R)    the Issuer obligation
Z_F = F_0 - Y_F - W_F          parked
C_U = ζ·Δ^gen_U                buffer
```

yielding `P_R = O_R`, `ρ = I_R`, `D = FMR = O_R + I_R`, `NAV_LP = (1-ι)Δ^gen_U`,
`V_F(W_F) = ι·Δ^gen_U`.

**Two refusals, both canon's:**

- `I_R = 0` reverts. Errata E-10: a zero premium seeds `Y_F = 0` and the pool cannot quote.
- `Z_F < 0` reverts, i.e. Proposition 7(iii): `FMR ≤ 2·O_R·(1-ζ)/(1-ζ+ι)`.

`P_R` needs no storage. Genesis mints the whole of `F_0` — `Y_F` to the pool, `W_F` to the
Issuer, `Z_F` parked on `MetaVifi` as a plain FT balance — so `S_F = ft.totalSupply()` and
`P_R = S_F/S_R` falls out of the token supplies. `dMark()` already computes it that way, and
becomes canon-correct without change.

## The contracts

**`MetaVifi`** (today's `Core`, renamed) holds custody and the registry: the singleton float
`A_U`, every vpAMM position, `nav()`, and

```solidity
struct Currency {
    FT ft; RT rt;
    IRateSource rateSource;
    PoolKey vpammKey; bool ftIsCurrency0;
    PoolKey ssammKey; address rwaFiat; address issuer;
    uint256 provision; uint256 premium; uint256 buffer;  // Δ^gen_U, I_R, ζ
    uint256 genesisOr;                                   // the O_R the construction was built at
}
mapping(bytes32 => Currency) internal currencies;
bytes32[] public currencyIds;
```

Storing `(provision, premium, buffer, genesisOr)` is registration state, not ledger — §5.7
already fixes `A^ss` and `f^ss` at registration. `W_F` is **derived** when `seedCurrency` needs
it, from those four (D116 in `DESIGN-varq-v4-surface.md` later replaced `seedCurrency`). The rate is one of them because genesis is a moment: `createCurrency`
minted the Issuer their `W_F` at the `O_R` it read, and a `W_F` re-derived from a later print
is a different number — too large to pay, or short enough to strand the remainder on them.

**`ViFiFactory`** does construction, and is bound into `MetaVifi` once by the deployer — the
same one-time pointer pattern as `setFloatStrategy`, per `DESIGN.md`'s state-setting
convention. `MetaVifi.registerCurrency` is `onlyFactory`.

## The two calls

**Replaced.** D116 in `DESIGN-varq-v4-surface.md` deletes `seedCurrency`.
`VifiKeeper.createCurrency` registers the currency and seeds the ssAMM in the same lock. D19 in
`DESIGN-custody.md` replaces the Curve pool with a Uniswap v4 pool and the ssAMM hook. The two
calls below are the design as first written.

**`createCurrency(CurrencyParams)`** — deployer-gated:

```solidity
struct CurrencyParams {
    string  name; string symbol;      // "ViFi NGN", "vNGN"
    address rwaFiat;                  // cNGN — the counter leg
    address rateSource;               // supplies O_R
    address issuer;                   // receives W_F; the only address that may seedCurrency
    uint256 provision;                // Δ^gen_U, USDC 6dp, drawn from MetaVifi's float
    uint256 premium;                  // I_R, WAD, strictly > 0
    uint256 buffer;                   // ζ, WAD fraction in [0, 1)
    uint256 ssammA; uint256 ssammFee; // A^ss = 100, f^ss = 0
    uint24  vpammFee; int24 vpammTickSpacing;
}
```

1. `GenesisMath.construct(...)`; revert on either refusal above
2. deploy `FT`/`RT`, minting gated to `MetaVifi`
3. `SSAMMHook.initializePool` then `PoolManager.initialize` the FT/rwaFiat pool at value
   parity, carried by the ssAMM hook (D19 supersedes the Curve pool this used to deploy)
4. `PoolManager.initialize` the RT/FT pool at the sqrt price implied by **`ρ = I_R`**
5. `MetaVifi.registerCurrency(...)` — draws `(1-ζ)Δ^gen_U` from the float, mints `F_0` and
   `X_R`, mints the full-range position **owned by `MetaVifi`**, sends `W_F` to the Issuer,
   parks `Z_F`

**`seedCurrency(bytes32 id)`** — Issuer-gated: pairs their `W_F` vFiat 1:1 by value with
rwaFiat (`W_F / 10**(18-d)` for a `d`-decimal counter leg, with `10**(18-d)` read back from
the scale `SSAMMHook.initializePool` froze rather than from a live `decimals()`) and
deposits both through
`SSAMMHook.addLiquidity`, which credits the Issuer's `shares` row — that row *is* `S_G`
(D22; there is no LP token to receive). §5.7's *"`S_G > 0` from birth"* becomes an
assertion.

## What the registry wipes

*Written as the plan, annotated with what actually landed. Half of it is still outstanding
and the section is a record, so the plan is marked rather than rewritten.*

Currency-scoped functions take an id. **Landed:** `oR(id)`, `pR(id)`, `rho(id)`,
`dMark(id)`, `navLP(id)`. **Not landed:** `split(id, …)`, `vF(id, …)`, `vR(id, …)` — `split`
is still singleton, and the two mark helpers stayed singleton because `navLP(id)` divides
both marks by `dMark(id)` inline rather than through an id-taking pair. The
`ft`/`rt`/`vpammKey`/`ftIsCurrency0`/`ssammKey` immutables are now fields of the registry
struct, but only the first four did not *move*: their singleton copies survive beside the
struct. `ssammKey` has no singleton counterpart — `openSsammPool` and the `ssammPool`
field went with Curve (D19), so the registry is the only place an ssAMM pool is named. `unlockCallback`
learns its pool from the unlock payload — as the whole `PoolKey` rather than as an id, which
is what lets one callback body serve both `seedVpamm` and `registerCurrency` with no fork.

**Deleted:** `openSsammPool`, and its guards and guard-tests. `openVpammPool` and `seedVpamm`
are **not** deleted and are still reachable: the milestone-1 construction path is what
`Genesis.t.sol` drives end to end, and it retires with that test or not at all.

**Unchanged, because canon makes them singleton:** `aU`, `putFloat`, `drawFloat`, `maxDraw`,
`setFloatStrategy`.

**`nav()` is `aU + navLP() + Σ navLP(id)`** over `currencyIds` — additive over BOTH books
rather than `Valuations.nav`'s pure sum, precisely because the singleton position above still
exists and a registry-only sum drops it. The `Σ` half brings the unbounded enumeration
protocol#37 exists to rule on; out of scope here, noted because the POC now carries the real
core's growth problem. The two terms cannot double-count: a registry entry's position sits in
a pool over an FT/RT pair `ViFiFactory` CREATEd for that entry alone, and `registerCurrency`
refuses a `vpammKey` naming any other pair.

`CoreFloatStrategy` becomes `MetaVifiFloatStrategy`.

## Verification

**Canon's own worked example is the acceptance test, and needs no fork.** Example 5 with
`Δ=100, O_R=18, I_R=10, ι=0.1`:

| `ζ` | expected |
|---|---|
| `0` (s0) | `X_R=100, Y_F=1000, k=10⁵, W_F=280, Z_F=520`; coverage `= 100 = S_R`; `NAV_LP=90`, `V_F(W_F)=10` |
| `0.05` (s2) | `X_R=95, Y_F=950, W_F=280, Z_F=480, C_U=5`; `NAV_LP=90` |

Both reproduce exactly from the formulas above, verified before this spec was written. The
feasibility ceiling at `ζ=0` is `32.727` against `FMR=28` — feasible, and a case just past it
gives the refusal test.

**Invariant I is corrected.** It becomes two assertions that can each fail: `ρ == I_R` and
`P_R == O_R`. Today's single `ρ ≈ O_R` passes only because of the seeding defect.

Fork tests then cover what the pure tests cannot: that the v4 pool initialises at the `I_R`
price, that the Curve pool (replaced by the v4 ssAMM pool, D19) takes the Issuer's 1:1 pair, and that `S_G > 0` from birth.

## What this does not do

- **No VFE ledger** (D13). `W_F`, `Z_F` and `C_U` are quantities, not booked state, so the §2
  invariants and the coverage identity cannot be asserted on-chain — only in `GenesisMath`'s
  pure tests against canon's example.
- **No multi-wrapper books.** §5.7 allows a set of SSAMM books per currency, one per listed
  wrapper, each with its own Guarantor book. This builds the `|w| = 1` case, which canon says
  is that form verbatim.
- **No Guarantor lifecycle** — no rent `B_U`, no cooldown `τ`, no `θ` gauge. Genesis only.
- **No `nav()` growth rule.** The enumeration is canon-shaped and unbounded.
- The **manipulable mark** recorded in `DESIGN.md` is unchanged: `nav()` still prices off a
  public zero-fee pool's `slot0`.
