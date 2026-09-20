# vifiUSDC — the ERC-7540 share vault

> Design note, written before any code, against `origin/main` @ `26e3794`. It answers five
> questions: rent or build, OPEN-14, OPEN-19, the core-side additions vifiUSDC needs, and the
> bytecode budget. It does not re-specify vifiUSDC — `tech-spec/vifiusdc-tech-spec.md` is the
> implementation contract and `mechanism-mechanics/vault.md` is the engineering decomposition.
> Neither is edited by this work.

---

## Why

The spec is complete and the requirements are written. What is not settled is (a) what we can
inherit, (b) two open decisions the spec itself marks as blocking, and (c) what the core has to
grow before vifiUSDC can call it. This note settles (a), recommends on (b), and prices (c).

Three findings below were not in the brief and change the shape of the work: `navL()` already
*is* canon's `N`; the float gate is a single slot that the Yearn strategy currently holds; and
fees on an immutable pair are a deploy-time decision, not an activation-time one.

---

## 1. Rent or build

**Recommendation: implement ERC-7540 directly against our spec. Use the OpenZeppelin
community-contracts base as a conformance reference, not a dependency.**

The scan is right that nothing is rentable as a deployable contract — Centrifuge V3 is BUSL-1.1
with an Additional Use Grant whose domain does not resolve, V2 is AGPL, and Maple, Lido, Veda,
Aave, Origin and EigenLayer are each licence-blocked. The live question is narrower: inherit the
MIT OZ community-contracts `ERC7540` base, or implement the interface ourselves?

**Inherit-the-base loses on four counts.**

1. **The audit argument is void.** The usual reason to inherit OZ is that the code is
   battle-tested. This base is not: OZ call it "a candidate for a future audited release". We own
   the audit either way — so inheritance buys no assurance, and it *adds* audit surface (the base,
   our overrides, and the interaction between them) rather than reducing it.
2. **The two mix-ins we would want encode the opposite decisions to canon.** `ERC7540DelayRedeem`
   sets `timepoint = clock() + redeemDelay(controller)` — a *per-request rolling cooldown*. Ours
   is a *fixed-cadence epoch with a shared cutoff* (OPEN-15): τ_cd attaches to the epoch, not to
   the request. And the claim path is first-claimant-drains where ours is pro-rata at the marks.
   These are not missing features we extend; they are a competing state machine we would have to
   disable. Overriding a base's central decisions is how you get a contract nobody can reason
   about — and the reasoning is the deliverable here, since the delay rule is the whole point.
3. **The repo's dependency posture already leans against it.** `AGENTS.md` §0: "OpenZeppelin
   utilities plus the Uniswap v4 stack the spec builds on… do NOT add Solady or a new math
   library, and implement protocol math in-house." community-contracts is a separate,
   explicitly-experimental repo — a new submodule, not the vendored `lib/openzeppelin-contracts`.
4. **What we actually want from OZ is already vendored and audited**: `ERC20`, `Math.mulDiv`,
   `SafeERC20`, and the `ERC4626` virtual-offset pattern for the inflation guard (§11.1 / OPEN-4).

**What we give up, and the mitigation.** Inheriting would have handed us the ERC-7540 conformance
surface for free — the operator model, the `(requestId, controller)` accounting, the reverting
previews, the 4626 read surface. That is real and fiddly. Mitigation: lift the *interface*
declarations (they are the EIP's), and use both the OZ base and `ERC4626-Alliance/ERC-7540-Reference`
as a **conformance test oracle** — differential-test our surface against the standard's expectations
rather than inheriting an implementation of them.

**Two things the scan establishes that belong in the note.**

- We are building shape 2 of three: *price at fulfilment, computed on-chain*. Shape 1 (price at
  request — `TimelockedAsyncRedeem`, Veda, Ethena) is exactly map OQ-3 option C, the run subsidy
  canon rejects. Shape 3 (price pushed in by the fulfiller — Centrifuge's
  `fulfillRedeemRequest(..., assets, shares)`) puts the price in a caller's hands with no on-chain
  computation, which we cannot have. Neither may creep in.
- **Requirements 4 and 5 together are a narrow filter — but not an empty one.** Most shipped
  systems fail it: they snapshot the price at request, charge the exiter (Lagoon's exit fee,
  Morpho's 2% `forceDeallocate`, Lido's `min()`), or stall the whole batch rather than paying
  pro-rata (Lagoon pays nobody on a short epoch; Cove hands shares back). **Centrifuge Protocol v3
  passes both**, in `SyncDepositVault` + `BatchRequestManager` on the hub — not the `AsyncVault` /
  `AsyncRequestManager` spoke pair an earlier read looked at. It is BUSL-1.1, so the blocker is the
  licence and not the mechanism. Amphor is the one MIT-*and*-audited async vault found (Sherlock,
  March 2024) but fails four of the seven requirements and has been dormant since 2024.

**So `BatchRequestManager` — not OZ — is our best conformance oracle.** It encodes canon's
decisions: epoch-batched, share-denominated approval, pro-rata claim, remainder queued, price
supplied separately. Reading BUSL is unrestricted, so this use costs nothing; we take no code, and
we do not seek a grant (it is a 17.7k-line hub-and-spoke system with its own accounting plane that
would duplicate MetaVifi's ledger — inheriting is not on offer and forking is not wanted).

Maple's cyclical manager is Definition 12 built and audited (BUSL, read-only) and Goldfinch's
`SeniorPool` is the closest permissive epoch/pro-rata algorithm — both are reference reading.
Heed Maple's own warning: they restrict their FIFO queue to permissioned pools "to avoid denial of
service attacks". Canon already chose epoch/pro-rata; that is the failure it avoids.

### 1.1 Pro-rata denomination and the rounding asymmetry

The same pro-rata rule appears in both reference implementations, in **different denominations**,
and the choice decides the rounding:

- **Centrifuge** computes the user's **share** payment:
  `pending.mulDiv(approvedShareAmount, pendingShareAmount)`.
- **Goldfinch** computes the user's **asset** payout:
  `epoch.usdcAllocated * wr.fiduRequested / epoch.fiduRequested`.

**We are share-denominated, following Centrifuge.** The spec already picked this at §7.6 —
`claimable = requested * paid / obligation − claimed` in shares, then `assets = mulDiv(shares, pE, 1e30)`
— and share-denomination is the right side here because `pE` is struck once per epoch, so
converting last keeps one price at one site.

**The rounding asymmetry.** Centrifuge computes the *same ratio twice with opposite rounding*: a
**ceiling** value discharges `userOrder.pending`, a **floor** value becomes the payout, and the
asset conversion floors a second time. Three roundings, deliberately asymmetric, costing a
claimant up to 1 wei per claim to stop unbounded drift in `sum(user.pending) <= pendingTotal`.

**Direction rule: round to protect the MetaVifi senior claimant.** vifiUSDC draws from `A_U`, and
`M_U = A_U + Σ E_U` sits under the backing bound `M_U ≤ value(AUM)`. Flooring what leaves means
vifiUSDC draws *less* than its exact entitlement and the residue stays in `A_U`, so rounding can
never erode the backing behind the Beta and Fiat claims. Over-drawing is the failure mode; a floor
makes it unreachable. This is `AGENTS.md` §3's favour-the-protocol rule, sharpened — and the
reason belongs in a comment at the site, because a future reader will see a claimant lose a wei
and want to "fix" it.

**Where our design differs structurally, and why the ceiling has no attachment point.** Centrifuge
carries `userOrder.pending` as mutable per-user state decremented on each claim, *alongside* a
separate `pendingTotal`. Two independently-mutated aggregates is precisely what drifts, and the
ceiling is the guard. Our spec derives claimability lazily from `(requested, paid, obligation,
claimed)` and stores no per-user pending aggregate (§3, §7.6), so that drift class is structurally
absent rather than defended against. What we do keep is the ceiling on the *discharge* side where
it exists: `withdraw` computes `shares = mulDivUp(assets, 1e30, pE)`, burning more shares per
asset. **Do not port Centrifuge's double-ratio mechanically** — port the direction rule, and pin
the structural difference with a test.

### 1.2 Finding: §7.6 over-delivers by exactly the exit fee

Checking the above surfaced a live defect in the spec's own claim path, latent only because fees
ship at zero — and Matthew has now ruled fees in, so it becomes reachable.

§7.4 strikes `gross = R_E·pE`, books `exitFee` through `accrueManagerFee`, and sets
`obligation = gross − exitFee` — **net**. `paid` therefore tracks funding against the *net*
payable. But §7.6 converts a claim at the **gross** price: `assets = mulDiv(shares, pE, 1e30)`.

Worked at the G-48 cap (1% exit fee, `R_E` = 1e6 shares, `pE` ≈ 1.05, fully funded):

```
gross            1,050,000,000,000
exitFee             10,500,000,000
obligation       1,039,500,000,000   <- what fund() supplies; paid maxes here
assets delivered 1,049,999,999,999
overdraw            10,499,999,999   <- exactly the exit fee
```

INV13 ("Σ delivered never exceeds `paid`") fails by the fee, on every epoch, for any nonzero
`exitFeeBps`. The fee is paid twice: once to `psi_U` at fulfilment and again to redeemers at claim.

**Canon is not the problem and needs no amendment.** [core-maths Proposition 12](https://github.com/ViFiLabs/protocol_design_docs/blob/main/research/mathdocs/core-maths.md)'s
exit row is consistent and complete: `A_U -= R·p_E`, delivered `(1−f_ex)·R·p_E`,
`T_U += f_ex·R·p_E`. The inconsistency is *internal to the component spec*, between §7.4's net
`obligation` and §7.6's gross conversion.

**Minimal fix: convert at the epoch's net realized rate, not at `pE`.**

```solidity
assets = mulDiv(shares, epochs[E].obligation, epochs[E].sharesRequested);   // floor
```

`obligation / R_E` *is* the net per-share payout. This is also intrinsically funded-bounded:
`Σ_c floor(claimable_c · obligation/R_E) ≤ (R_E · paid/obligation) · (obligation/R_E) = paid`, so
INV13 holds by construction rather than by a check. `pE` stays canon's true settlement price
`N(t_f)/s(t_f)`, still stored and emitted; only the payout uses the net rate. At `f_ex = 0` the two
coincide exactly, which is why this has never shown up.

This is the vifiUSDC spec's to fix and **that document is another author's** — recorded here and on
#201/#202, not edited.

---

## 2. Finding: `navL()` already *is* canon's `N`

The brief says `core.nav()` is absent and `navL()` "is not the same quantity". The first half is
right; the second is not, and the difference matters because it shrinks the core ask from new
logic to a decimal domain.

Canon (`core-maths.md:661`, Definition 11):

```
NAV_LP = Q_U + C_U + H_U + V_R(X_R) + V_F(Y_F) + V_F(Z_F) + V_R(Z_R)
N      = A_U + Σ_i NAV_LP(i)
```

Code (`src/MetaVifi.sol:2416`):

```solidity
function navL() public view returns (uint256) {
    uint256 total = aU;
    for (...) {
        (uint256 position, uint256 parked) = _marks(id);
        total += c.qU + c.hU + _headroom(c) + (position + parked) / USDC_TO_WAD;
    }
    return total;
}
```

Term for term:

| canon | code | where |
|---|---|---|
| `A_U` | `aU` | `MetaVifi.sol:404` |
| `Q_U` | `c.qU` | — |
| `H_U` | `c.hU` | — |
| `C_U` | `_headroom(c)` = `c.sU - S_R` | `CoreLib.headroom` |
| `V_R(X_R) + V_F(Y_F)` (= `V_P`) | `position` | `MetaVifi._marks` |
| `V_F(Z_F) + V_R(Z_R)` | `parked` | `MetaVifi._marks` |

It is canon's `N`, exactly, and `B_U` is correctly excluded (the docblock argues it: "`c.qU` and
NOT `c.bU`"). Two gaps remain, neither of them composition:

1. **Decimal domain.** `navL()` returns USDC-6; vifiUSDC needs 18d WAD (vifiusdc §2.2; vificore
   §6.6 "Named views do not scale… `nav()` returns 18d WAD").
2. **Rounding direction.** `navL()` floors the marks per currency. vificore already rules against
   that for this read: *"flooring `N` understates it, which on the deposit path mints more shares
   and so rounds toward the depositor, against the policy."* vifiUSDC pricing off today's `navL()`
   would break INV1 by construction.

**So `nav()` is a decimal-domain sibling of a working, canon-faithful sum.** Recommended shape —
compute once in WAD, floor once for the existing consumer:

```solidity
function _navWad() internal view returns (uint256);   // canon N, 18d WAD, unfloored
function nav()  external view returns (uint256) { return _navWad(); }
function navL() public   view returns (uint256) { return _navWad() / USDC_TO_WAD; }
```

**One caveat to carry into the PR.** Today `navL()` floors *per currency*; `_navWad() / 1e12`
floors *once over the whole sum*. They differ by up to `(nCurrencies − 1)` 6dp units.
`navL()`'s own docblock already prefers one floor ("Fewer floors is the more faithful number and
the direction is still down"), so the change moves the way that docblock argues — but it is an
observable change, and `MetaVifiFloatStrategy._harvestAndReport` returns `navL()`, so the Yearn
share price moves by those few units at the cutover. Name it rather than let it surface as a
snapshot diff.

---

## 3. Finding: the float gate is one slot, and Yearn holds it

`putFloat`/`drawFloat` are gated `onlyFloatStrategy` against `address internal floatStrategy`
(`MetaVifi.sol:408`), bound once by `setFloatStrategy` and never re-pointable
(`MetaVifi.sol:564`). Issue #119 wants a non-rotatable **vault** binding on the same pair.

These are the same slot. If both `MetaVifiFloatStrategy` and `VifiUSDC` must draw from `A_U`,
either the gate admits two addresses — which breaks INV4 and the access invariant, since two
addresses then reach the float — or the Yearn seam goes first.

**So removing `MetaVifiFloatStrategy` is a correctness precondition for vifiUSDC, not cleanup.**
Per instruction I am scoping it, not doing it: it is a core-side change and belongs with #119.

---

## 4. Finding: fees on an immutable pair are a deploy-time decision

§8 ships the four fee params frozen at 0 and Owner-activatable within the G-48 caps, and OPEN-7
files `core.accrueManagerFee` as "before fee activation, not MVP". But D-J/D-K make **both**
contracts immutable.

vifiUSDC can ship with the call site — it never fires at `f = 0`. The core cannot. If the core
deploys without `accrueManagerFee` and is immutable, then no Owner can ever activate a fee on that
deployment: the first activation reverts at the first accrual, permanently.

**OPEN-7 is therefore not "before fee activation". It is before core deploy**, or the team accepts
fees-never on this deployment and vifiUSDC ships without the four params.

**RULED (Matthew, 2026-09-20): fees are in, and `accrueManagerFee` goes into the core at deploy.**
The deployment is intended to be the lasting one, so closing that door permanently is not
acceptable. Shape:

- **values in `config.toml`, default 0** (per `AGENTS.md` §8 — a ViFi decision an operator retunes
  per deployment is config, not a Solidity constant);
- **a compiled ceiling, and deliberately no compiled floor** — zero must remain a legal setting, so
  a floor would be wrong;
- ceilings are G-48's, already in `mechanism-mechanics/vault.md`'s parameter table:
  `entryFee_max` / `exitFee_max` **1% / 1%**, `mgmtFee_max` **2%/yr**, `perfFee_max` **20%**.

**A distinction to carry into the code comments,** because the next reader will hit the apparent
contradiction: CM §7.1 forbids an **exiter-specific haircut** — a *price* that differs for the
person leaving, like Lido's `min(rate_at_request, rate_at_finalisation)`. A disclosed, symmetric,
capped fee is a different object, and canon explicitly provides for one (Definition 14, G-50).
**No haircut on the price; a permitted capped fee on top.**

---

## 5. OPEN-14 — funded-cash custody

**The custody half is already determined, and docs#139 does the work.** Four canon arguments:
Definition 14 / Proposition 12 close the partition, and a core-side escrow of funded-but-unclaimed
cash is a new asset location with no claimant (the shares owed it burned at fulfilment);
Definition 16 measures `D_E = max(0, Ô_E − A_U)` against the whole float; Definition 12 needs the
pot fungible so stakes fund unstakes; Proposition 12's exit row is the *completed* exit. Net: vifiUSDC
draws nothing at fulfilment; `A_U` is debited only at claim, by `drawFloat`, for exactly the
delivered amount. The spec's two candidates were never two custody models — the escrow branch is
not available.

The live question is the narrow one #139 isolates:

> **Does `epochs[E].paid` bind the core?**

**Recommendation: yes — a reserved scalar (#139's answer A).**

- **It adds no asset location.** The cash stays in `A_U`; the reserve is a constraint on one
  passage, not a bucket. That is precisely the property whose absence killed the escrow branch.
- **It is the only answer that makes `claimableRedeemRequest` executable.** Under "nothing", the
  Allocator's `FloatToHub` gate is a *direction* condition (net inflow, core-maths §5.4) that
  knows nothing about the queue, so it can move float vifiUSDC has already published as
  claimable. ERC-7540 integrators — and the Morpho listing §11.2 names — treat `maxRedeem` and
  `claimableRedeemRequest` as executable. A view that reverts on execution is a composability
  break, and it is the one thing the delay rule does *not* license: the rule permits paying late,
  not publishing a claim the contract cannot honour.
- **The buffer floor (answer B) is the wrong instrument.** It is a statistical backstop sized off
  an outflow quantile with a 1%-of-NAV minimum; an `outstandingObligation` routinely exceeds 1% of
  NAV. To cover a struck obligation it would have to be resized to
  `max(z_q·dist, outstandingObligation)` — a reserved scalar with extra steps, plus a coupling to
  #110, which is itself still asking how the floor should be keyed.
- **Cost is one scalar.** The core learns one number about the queue, never the queue.

Shape, ceiling-first per the P8 R3 ruling #139 cites:

```solidity
uint256 public reservedForVault;                        // committed, undelivered
function reserveFloat(uint256 ceiling) external onlyVault returns (uint256 reserved);
```

- `reserveFloat` takes `min(ceiling, aU − reservedForVault)` and returns what it actually took.
  `fund(E)` passes `obligation − paid` and sets `paid += reserved`.
- `drawFloat` decrements `reservedForVault` alongside `aU`.
- the airlock's `FloatToHub` bound becomes `aU − reservedForVault`.

**This also closes an internal inconsistency in the spec.** §7.4 step 2 computes
`avail = min(deliverable A_U, obligation − paid)`, but §4's crossing table — "anything not listed
here does not exist" — has no call for reading `A_U`. Under the ceiling shape vifiUSDC never reads
the float at all, and the step dissolves.

**The trade, named.** A reserve makes a committed slice undeployable, so it costs yield for as long
as redeemers leave claims uncollected — an unbounded window, because claiming is pull-based. That
is the price of an honest `claimableRedeemRequest`. There is no mechanism that avoids it; the only
bound is behavioural (claims arrive after fulfilment, and the cooldown is where assembly happens).

**One canon consequence to surface, not to resolve.** Definition 16's `D_E = max(0, Ô_E − A_U)`
measures the recall need against the whole float. With a reserve live, `A_U` there must mean the
*unreserved* float, or the recall planner over-counts deliverable cash by exactly the reserved
amount. Under strict serialization (INV7) that window is real: epoch `E` can be fully funded but
not fully claimed while `E+1` assembles. Adopting answer A therefore needs either a Definition 16
amendment or an explicit statement that the assembly target reads the unreserved float. This is a
consequence of a decision canon has not yet made, not a contradiction of one — flagged per the
workspace rule, and for the core team to rule on with the rest of #139.

---

## 6. OPEN-19 — spot-mark share pricing, after #178

**One correction to the brief: the exposure is bounded *upward* and effectively unbounded
*downward*, and it is the downward direction that hurts vifiUSDC.**

`D = P_R + rho` does give `ΔD/D = (k−1)·rho/D` for a k-fold skew on `rho`. But `D` is a denominator
shared by numerators that move on the same swap, so the mark does not follow `D`. With the pool on
a constant product `k = X_R·Y_F`, Lemma 1's two equal-valued legs give

```
position(rho) = 2·√(k·rho) / (P_R + rho)
```

which is maximised at **rho = P_R** and falls to zero in both limits. On canon's own reference VFE
(Example 1 / Example 5 s0: `X_R = 100, Y_F = 1000, P_R = 18, rho = 10, D = 28, position = 71.43`):

| rho | X_R | Y_F | position | vs base |
|---|---|---|---|---|
| 1 | 316.2 | 316.2 | 33.29 | −53.4% |
| 5 | 141.4 | 707.1 | 61.49 | −13.9% |
| **10** (base) | 100.0 | 1000.0 | **71.43** | — |
| 18 (= `P_R`, max) | 74.5 | 1341.6 | 74.54 | **+4.3%** |
| 100 | 31.6 | 3162.3 | 53.60 | −25.0% |

The parked book behaves the same way: `parked = (Z_R·rho + Z_F)/D` is bounded between `Z_F/P_R`
and `Z_R`.

So the ceiling on NAV-*up* manipulation is small and structural (+4.3% at this geometry, capped at
`rho = P_R`). The floor on NAV-*down* is ~0 — the entire marked position and parked value can be
walked toward zero. **vifiUSDC's exploitable direction is exactly the unbounded one:**
`shares = net·s / N_live`, so a depressed `N_live` mints more shares. Pushing `rho` 10 → 1 on this
VFE costs roughly $4 of round-trip fee at 30 bps and moves $38 of mark. That is #178's "movable for
a few dollars", and against a synchronous deposit it is a dilution lever, not a rounding artifact.

**But it is not vifiUSDC's bug, and vifiUSDC must not fix it.**

1. **A vault-side clamp would be the first stored price in the contract.** TWAP, deviation band,
   last-good-NAV — each stores a price, contradicting layer 0 commitment 2 ("nothing stores a
   price; every mint and burn computes it at execution time") and the boundary rule ("vifiUSDC
   stores quantities (shares), never prices"). The mechanism's own foundation excludes it.
2. **The manipulable quantity is a core mark**, and #178 already states the fix at the right layer:
   "a pool operation initiated by an outsider, including the ERC-6909 take route, cannot change
   what `navL()` reports."

**Recommendation: treat OPEN-19 as a precondition on the interface, not a blocker on the code.**
vifiUSDC declares what it requires of `nav()` — *not movable by an unprivileged same-transaction
action* — and tests that requirement against a mock core whose NAV an attacker actor tries to move
inside a `deposit`. Deposit code can be written now: its shape is one read from the core either way.

What the docs#145 ruling can still change is *which* read (live `nav()` versus a settlement or
lagged mark). That is a one-line change at one call site, or at most one extra row in §4's crossing
table — not a redesign. **So OPEN-19 blocks deploy, not development, and #178 is the thing that
actually clears it.**

---

## 7. Core-side additions — the exact list

Nothing here is built by this work. Each row is a signature and a semantic vifiUSDC needs, for
scheduling.

| # | Addition | Signature | Semantics | Issue | Blocking |
|---|---|---|---|---|---|
| 1 | NAV read | `function nav() external view returns (uint256)` | canon `N = A_U + Σ NAV_LP(i)`, **18d WAD, unfloored**. Same sum `navL()` already computes; see §2 for the `_navWad()` shape | new (relates #37) | **yes** — deposit + fulfilment |
| 2 | `navL` zero-supply fix | — | `pR` must answer at `S_R == 0` instead of panicking `DIVISION_BY_ZERO`, so a fully-claimed currency contributes zero rather than taking the whole registry's view down | **#187** | **yes** — liveness bound on every vault path |
| 3 | Protocol pause read | `function isPaused() external view returns (bool)` | `block.timestamp < pausedUntil` on the **singleton** only; per-VFE pauses do not gate vifiUSDC (INV14) | **#120** | **yes** — every mutating entry |
| 4 | Non-rotatable vault binding | `setVault(address)` once; `putFloat`/`drawFloat` become `onlyVault` | replaces the `floatStrategy` slot. See §3: the Yearn seam must go first or two addresses reach `A_U` | **#119** (+ seam removal) | **yes** — the whole asset path |
| 5 | Reserve scalar *(if OPEN-14 lands on answer A)* | `uint256 public reservedForVault;`<br>`function reserveFloat(uint256 ceiling) external onlyVault returns (uint256 reserved)` | ceiling-shaped; `drawFloat` decrements it; `FloatToHub` bounds on `aU − reservedForVault` | docs#139 | **yes** — `fund()` and claim |
| 6 | Manager-fee accrual | `function accrueManagerFee(uint256 assets6) external onlyVault` | books an `A_U → ψ_U` reclassification (R-2) | OPEN-7 | **see §4** — before *core deploy*, not before activation |
| 7 | Mark manipulability | — | `nav()` must not be movable by an unprivileged same-transaction action | **#178** | blocks **deploy**, not development |
| 8 | Event-surface gate | — | admit `src/interfaces/IVifiUSDC.sol` as a second declaration site, or the first vault commit fails the hook | **#118** | **yes** — literally the first commit |

Explicitly **not** requested by this work: the buffer floor (OQ-4 — it bounds core-side deployment,
not vifiUSDC, and nothing implements it today); any `assembleEpoch`-style sourcing hook (vifiUSDC
never decides or triggers sourcing); the settlement divest reaching `drawFloat` (it hooks the take
leg; recorded in docs#140).

**Filing gap.** #118 and #120 both refer to "vifiUSDC skeleton issue" / "the vifiUSDC pause issue",
and no such issue exists on the repo. The vifiUSDC issue set has not been filed.

---

## 8. Bytecode

Measured on this worktree, `forge build --sizes` at `origin/main` @ `26e3794`
(`optimizer_runs = 200`, `via_ir = true`):

| contract | runtime | EIP-170 spare |
|---|---|---|
| `MetaVifi` | **19,770 B** | **4,806 B** |
| `ViFiRouter` | 4,888 B | 19,688 B |
| `MetaVifiFloatStrategy` | 1,482 B | 23,094 B |
| `AirlockLib` | 9,091 B | (library) |
| `TerminationLib` | 4,176 B | (library) |
| `WaterfallLib` | 3,317 B | (library) |

**The 566 B figure in the brief is the `feat/termination-module` branch, not `main`.** Measured
there, `MetaVifi` is 24,010 B with 566 B spare — so the termination module costs 4,240 B of
headroom. This matters for scheduling: the core additions above land on **4,806 B of room if they
go before #181, and on ~566 B if they go after.**

**vifiUSDC's own size is not the constraint.** `VifiUSDC` is a fresh contract with the full
24,576 B. Estimate by part: ERC-20 share ledger ~2.5 KB; ERC-7540 operator model and request/claim
views ~1.5 KB; the epoch machine (`rollOpenEpoch`, `requestRedeem`, `fulfillEpoch`, `fund`,
`redeem`, `withdraw`, `claimHead`) ~4 KB; the ERC-4626 read surface ~2 KB; fee scaffolding ~1 KB;
virtual-offset guard ~0.3 KB. **~11–13 KB, roughly half the limit.** Comfortable, and it stays
comfortable because vifiUSDC holds no math library and no asset handling.

**The core delta is the constraint.** Rough marginal cost of rows 1–5:

| addition | estimate |
|---|---|
| `nav()` via the `_navWad()` refactor | **~0 to −150 B** (one loop replaces one loop; `navL()` becomes a division) |
| #187 `pR` zero-supply guard | ~50–100 B |
| `isPaused()` + singleton `pausedUntil` + Guardian setter | ~400–600 B |
| vault binding (#119), net of the `floatStrategy` slot it replaces | ~0–100 B |
| `reserveFloat` + `reservedForVault` + the `FloatToHub` bound | ~150–250 B |
| **total** | **~600 B – 1.1 KB** |

That fits `main` with room to spare and does **not** fit the termination branch's 566 B. If the
additions land after #181, the extraction lever is required — the same one that bought 4,614 B in
M10 (`WaterfallLib`/`AirlockLib`/`TerminationLib` as `external` library functions, i.e.
DELEGATECALLs rather than inlined copies). Moving the pause state and the reserve accounting into a
small `VaultBoundaryLib` is the obvious shape, and it is cheaper to decide now than to discover at
the PR gate, where `forge build --sizes` is a hard CI check.

---

## 9. What this note does not do

- Does not edit `tech-spec/vifiusdc-tech-spec.md` or `mechanism-mechanics/vault.md`.
- Does not implement any core-side crossing, or remove the Yearn seam.
- Does not implement the buffer floor (OQ-4).
- Does not relitigate the in-spec decisions: 18-decimal shares (OPEN-1), strict serialization
  (OPEN-3), `requestId` = epoch index (OPEN-13), fixed epoch cadence (OPEN-15).
- Does not pre-empt the docs#145 canon ruling or the docs#139 core-team ruling. It recommends on
  both and names what changes under each answer.

## 10. Decision status

| # | Item | Status |
|---|---|---|
| OPEN-7 / fees (§4) | `accrueManagerFee` at core deploy? | **RULED 2026-09-20** — fees in, `config.toml` values, compiled ceiling, no floor |
| Build shape (§1) | inherit or implement? | **RULED 2026-09-20** — implement Definition 12's shape; no code adopted; Centrifuge `BatchRequestManager` as conformance oracle; no licence grant sought |
| docs#139 / OPEN-14 | does `paid` bind the core? | **open** — recommended: yes, reserved scalar (§5). Gates **fulfilment and claim only**; carries the Definition 16 consequence |
| docs#145 / OPEN-19 | which mark may a share operation observe? | **RULED 2026-09-20** — per surface (docs#156), then superseded for this build by the settled-NAV ruling (§11) |
| Observation gate (§11) | freshness gate, or a settled NAV? | **RULED 2026-09-20** — core-side settled NAV; replaces #197's degradation arm and #201's postponement gate |
| Fulfilment's read (§11.1) | settled or live at `fulfillEpoch`? | **RULED 2026-09-20** — live, canon intact; the settled/live seam is accepted and bounded by the cooldown |

**What is buildable now:** the ERC-20 share layer, the request queue and its state,
`requestRedeem`, the epoch roll and cutoff, the fee configuration surface, and every view. None of
these depend on where committed cash sits. The `fulfillEpoch`, `fund` and claim **bodies** stay
unwritten until OPEN-14 lands.

---

## 11. The settled NAV, and the one conflict it leaves

**RULED (Matthew, 2026-09-20): a core-side settled NAV.** The core keeps a stored figure that only
a privileged resync moves, with the delta glided in over `navUnlockPeriod`; share operations price
against that rather than against the live sum. This replaces #197's degradation arm and #201's
postponement gate, both of which are now unnecessary.

**Why it meets the no-regression bar where a freshness gate does not.** The bar is that this build
must not ship less protection than the `MetaVifiFloatStrategy` it replaces, whose defence is that a
deposit credits a *stored* total by exactly the assets taken — deposit-time manipulation is
impossible, not merely guarded. The settled NAV reproduces that directly: `putFloat`, `drawFloat`
and `accrueManagerFee` move it by exactly the dollars that moved, so **there is no live read in the
minting path to bracket**. A same-block cleanliness gate, by contrast, permits a live read the
moment marks look clean, and is bypassed by moving marks in block `N−1` and depositing in block `N`.

Marks reach the figure only through `resyncNav`, which is privileged and glided — so a manipulated
resync moves the price by a bounded slice before the next one corrects it, and a correct resync
still cannot step it. That is Yearn's `profitMaxUnlockTime` shape, kept deliberately.

### 11.1 The conflict: fulfilment cannot use it

Canon [Definition 12](https://github.com/ViFiLabs/protocol_design_docs/blob/main/research/mathdocs/core-maths.md)
is explicit that the settlement price is *"computed **after** all realization-correcting marks from
the epoch's own assembly (a Tier-1 redemption realizing off its mark re-marks the position before
settlement — **prices are always the corrected truth**)"*.

A smoothed NAV lags exactly those marks. If an AYC realizes below its mark during assembly, a
glided figure carries only part of that correction into `pE`, and the uncarried remainder lands on
the holders who stayed — **which is the failure mode Definition 12's realization correction exists
to prevent**. So `fulfillEpoch` is built against the live netted NAV, not the settled one, and the
ruling's "fulfil → navSettled(), no postponement needed" is not implementable as stated without
amending canon.

**This leaves two reads, and the seam between them is real.** Deposits price against the settled
figure, fulfilment against the live one. Where settled sits below live, a depositor mints cheap and
redeems at the higher live price — profiting at the holders' expense. The window is bounded by the
cooldown (at least one day, and the keeper's resync closes the gap inside it), so it is not
unbounded, but it is not nothing either, and it is a seam the single-ratio design did not have.

**The two cannot both be fixed by choosing one read:**

| | fulfil on settled | fulfil on live (built) |
|---|---|---|
| Definition 12's corrected truth | **violated** — the gap lands on stayers | upheld |
| settled/live arbitrage | none — one ratio | present, bounded by the cooldown |
| INV15's "every share-ratio read uses `N_live`" | holds, against the settled base | two bases |

**RULED (Matthew, 2026-09-20): keep the live read at fulfilment.** Canon stays intact and the
settled/live seam is accepted as a known, bounded exposure. What bounds it, concretely:

- **A deposit cannot exit inside the gap.** Redemption is asynchronous, so the earliest exit is the
  next epoch's fulfilment — at least one cooldown away, and the cooldown's own floor is the slowest
  admitted AYC's redemption latency. There is no same-transaction or same-block round trip.
- **A resync closes it outright.** After `resyncNav` the settled figure equals the live sum, so the
  seam is zero until the marks next move. Keeping it small is therefore a keeper cadence question,
  not a protocol one.
- **It is one-directional and self-limiting.** It only pays while settled sits *below* live, which
  is the state a resync is for; a keeper that resyncs on any material mark movement leaves nothing
  to ride.

**A second residual, distinct from the seam and not closed by the settled NAV.** Keeping the live
read at fulfilment keeps a live mark there, so an outsider can move `rho` in the block a strike
lands. The settled figure does not help, because fulfilment deliberately does not read it. This is
narrower than the deposit surface was — a strike is keeper-timed, so an attacker positions around
it rather than choosing the moment — but it is open, and it is the part of OPEN-19 that survives on
the fulfilment side. [protocol#205](https://github.com/ViFiLabs/protocol/issues/205) closes it with
a `beforeSwap` hook stamping a `poolId`-keyed top-of-block price and shutting the vpAMM to
non-MetaVifi swaps. Until it lands this is disclosed rather than defended, and no vault-side change
would fix it — a clamp here would be the stored price layer 0 forbids.

The other residual risk is a keeper that stops resyncing while marks drift upward. That is the same
liveness dependency the rented strategy already carries — its `report()` is what moves its stored
total — so the migration does not introduce it.

## 12. The issue set

Filed 2026-09-20, one per vertical, with the dependency graph wired as GitHub `blocked-by` edges.

| # | Issue | Blocked by |
|---|---|---|
| #196 | `feat(vault)`: the VifiUSDC skeleton and share ledger | #118 |
| #197 | `feat(vault)`: synchronous deposit at live NAV | #196, #203, #119, #120 |
| #198 | `feat(vault)`: the epoch machine — request, roll and cutoff | #196, #120 |
| #199 | `feat(vault)`: the ERC-4626 and ERC-7540 read surface | #196, #203 |
| #200 | `feat(vault)`: fee configuration and accrual call sites | #196 |
| #201 | `feat(vault)`: fulfilment and the delay rule | #198, #203, #120 · **docs#139** |
| #202 | `feat(vault)`: claim — redeem, withdraw and the head epoch | #201, #119, #120 |
| #203 | `feat(core)`: `nav()` as an 18-decimal WAD read | #187 |

#201 and #202 are the two that OPEN-14 gates; both say so in their **Out of scope**. Everything
else is blocked only on core-side work that already has a ticket.
