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

Canon (core-maths section 7.1, Definition 11):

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
NOT `c.bU`"). A terminated entry is skipped (D127): its `NAV_LP` collapsed to `A_U` at the touch,
and what its escrow still holds is the user claim and the rent. Two gaps remain, neither of them composition:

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

**Closed since.** [Issue #178](https://github.com/ViFiLabs/protocol/issues/178) is closed.
`vpAMMHook` admits swaps and liquidity only from the core (`DESIGN-varq-v4-surface.md` D108, D130),
so an unprivileged caller cannot move the mark.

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
| 7 | Mark manipulability | — | `nav()` must not be movable by an unprivileged same-transaction action | **#178** | blocks **deploy**, not development; **cleared**: [issue #178](https://github.com/ViFiLabs/protocol/issues/178) is closed (D108, D130) |
| 8 | Event-surface gate | — | admit `src/interfaces/IVifiUSDC.sol` as a second declaration site, or the first vault commit fails the hook | **#118** | **yes** — literally the first commit |

| 9 | Buffer floor *(added after the note was written — see below)* | `function bufferFloor() external view returns (uint256)`; `deployableFloat()` subtracts it | canon's OQ-4 hardcoded minimum of **1% of vault NAV**; bounds **deployment** only, never `maxDraw()` | OQ-4 | no — but it is the guarantee the epoch machine's deliverability rests on |

Explicitly **not** requested by this work: any `assembleEpoch`-style sourcing hook (vifiUSDC never
decides or triggers sourcing); the settlement divest reaching `drawFloat` (it hooks the take leg;
recorded in docs#140).

**Row 9 reverses what this note originally said**, which was that the buffer floor was out of scope
because "it bounds core-side deployment, not vifiUSDC, and nothing implements it today". The second
half was the finding and it was correct: no floor existed anywhere in `src/`, and a genesis could
draw `A_U` to zero. The first half does not follow from it. vifiUSDC's whole promise is that an
epoch's obligation is deliverable, and a float that deployment may legally empty is exactly the
condition under which it is not. Canon puts the guarantee on the deployment side precisely so the
redemption side never has to check for it, which makes it this PR's business rather than someone
else's.

What ships is only the half that needs no role: the hardcoded 1%-of-NAV minimum. The Curator's
settable floor (a `z_q` quantile of net outflows over the slowest admitted AYC latency) and its
25%-per-epoch decrease limit are governance work, and `mechanism-mechanics/vault.md` already draws
the line in the same place — "the sizing math is a Curator-side (off-chain) computation; the chain
enforces only the hardcoded minimum and the decrease limit."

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
| docs#139 / OPEN-14 | does `paid` bind the core? | **RULED 2026-10-06 and built in this repo**: the `aResU` reservation (see *PR #204 review corrections* below). Docs [issue #139](https://github.com/ViFiLabs/protocol_design_docs/issues/139) stays open until docs [PR #157](https://github.com/ViFiLabs/protocol_design_docs/pull/157) lands. Was: **open** — recommended: yes, reserved scalar (§5). Gates **fulfilment and claim only**; carries the Definition 16 consequence |
| docs#145 / OPEN-19 | which mark may a share operation observe? | **RULED 2026-09-20** — per surface (docs#156), then superseded for this build by the settled-NAV ruling (§11) |
| Observation gate (§11) | freshness gate, or a settled NAV? | **RULED then WITHDRAWN 2026-09-20** — settled NAV is stale by construction; the gate + degrade-to-request arm stood until 2026-09-27 |
| Fulfilment's read | settled or live at `fulfillEpoch`? | **moot** — one ratio again; everything reads live `nav()` |
| Observation gates (§11) | gate the deposit or the fulfilment on a clean mark? | **RULED 2026-09-27** — no, on either. Deposit prices at live `N` with no request fallback; fulfilment strikes `p_E` at live `N` when called. `gamma` on both legs and the entry and exit fees price a bracket (docs#156) |
| Callback reads and stale marks (audit, 2026-10-08) | does `gamma` also cover a read from inside a swap callback, and may a price be struck on an unmarked venue? | **RULED 2026-10-08** — no, and no. The vault seams refuse inside any core door, and every deposit and strike marks first (see *Audit corrections* below). The 2026-09-27 no-gate ruling stands for completed trades |

**What is buildable now:** the ERC-20 share layer, the request queue and its state,
`requestRedeem`, the epoch roll and cutoff, the fee configuration surface, and every view. None of
these depend on where committed cash sits. The `fulfillEpoch`, `fund` and claim **bodies** stay
unwritten until OPEN-14 lands.

**Since then:** OPEN-14 is built, and the `fulfillEpoch`, `fund` and claim bodies are written in
`src/vault/VifiUSDC.sol`.

---

## 11. The settled NAV, proposed and withdrawn

A core-side settled NAV was ruled on 2026-09-20 and **withdrawn the same day**. It is recorded
here because the reasoning that killed it is the reasoning that governs what replaces it.

The shape was: a stored figure moved by flows exactly and by marks only through a privileged,
glided `resyncNav`, with share operations pricing against it. It met the no-regression bar by
construction — no live read in the minting path means nothing to bracket.

**Why it was withdrawn.** Building it forced fulfilment onto a separate live read, because canon's
Definition 12 requires `p_E` struck *after* the epoch's own realization-correcting marks and a
glided figure lags exactly those. That objection generalises: **a settled NAV is stale by
construction, and the argument against gliding at fulfilment is an argument against gliding
anywhere.** The observation gate is not stale — it reads the live, fully-corrected value and
changes only *when* the read may happen, never *what* is read. So the gate is compatible with
Definition 12 where a glided figure is not. (The gate itself was later dropped, below.)

The two-read seam the settled design created — deposits on settled, fulfilment on live, with a
depositor able to mint cheap and redeem at the higher price — disappears with it. There is one
ratio again.

**Both observation gates were ruled out on 2026-09-27.** The synchronous deposit prices at the
live `N` with no clean-mark gate, and never degrades to a request or reverts on an unclean mark. On an
active chain any user-routed VARQ move dirtied the block, which pushed most deposits async.
#214's `vpAMMHook` admits only `MetaVifi`'s own swaps, so a sandwich around a deposit must move
the mark through expansion and contraction and pay `gamma` on both legs, plus the entry fee at
deposit and the exit fee at fulfilment (G-50 caps, default zero). Fulfilment likewise strikes `p_E`
at live `N` when `fulfillEpoch` is called, with no postponement; a redeemer who brackets it pays
`gamma` on both legs, since the exit fee is paid either way. This supersedes the degrade and
revert arms (docs#159, protocol#208), the fulfilment gate, and #207's door. docs#156 carries the
ruling. The 2026-09-20 no-regression bar against Yearn's stored mark no longer binds, since
vifiUSDC replaces the Yearn strategy outright.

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

## PR #204 review corrections (7 October 2026)

The [review](https://github.com/ViFiLabs/protocol/pull/204#pullrequestreview-5362500147)
identified claim, loss, mint, and fee defects. These rules replace the affected
implementation details above.

- A fulfilled request with no possible remaining raw USDC payment does not block
  a later request. Both cursor paths skip it. `clearDust(controller)` can discharge
  up to 32 such entries without a positive claim. An unfunded request that can pay
  after more funding stays in the queue.
- `paid` records cumulative **nominal reservations**. `aResU` records their remaining
  nominal amount. **Ruled 2026-10-06: the reservation is the Vault's last stage**, past
  the forced realization and ahead of Beta. `MetaVifi._markLedger` hands the loss ladder
  `aU - aResU` as the float and carries the reservation on the senior side of `M_U`
  beside the purse, so a booked loss never writes it down and `aU >= aResU` always holds.
  The core exposes the reservation's current backing through `vaultLiquidity()`; it falls
  short of `reserved` only while a shortfall past the whole Vault claim stays unbooked,
  because this build has no stage 4 or 5 to book it (#184). While `backing < reserved`
  all collection is suspended, since partial draws against an impaired shared reserve
  could favor the first caller, and it resumes when custody backs the reserve again. No
  claim is written down.
- Free float is `max(0, maxDraw() - aResU)`. Funding and non-vault consumers cannot
  use an unbooked custody loss or cash promised to existing claimants. `epochAt().paid`
  alone is not a current payment promise. Read the claim limits instead.
- Venue friction is booked after the interaction against `max(0, aU - aResU)`.
  The cost is already visible in custody, so applying the live custody limit again
  would count it twice. This correction reads only singleton storage and does not
  make a payment scan the currency registry. Reserved float cannot pay the cost.
- Fulfilment requires a zero custody impairment residual before fees, burn, and
  price fixation (ruled 2026-10-06). Apply the loss mark through the keeper first. A
  shortfall past the whole Vault claim stays unbooked until #184 adds stages 4 and 5, so
  fulfilment stays shut in that state, which is the solvency statement it is. This check does
  not reject a same-block pool trade and does not restore the dropped observation
  gate. Pool mark influence and the permissionless choice of strike time remain.
- Epoch-level counters track discharged shares and delivered assets. When all
  requested shares are discharged, the remaining obligation is removed and its
  funded residue is released without a token transfer. The residue remains with
  the protocol; no final caller receives an extra payout.
- `mint` accrues time fees before pricing and mints the exact requested shares.
  Asset conversion rounds up at the final raw-USDC boundary. The gross payment
  includes the floor-based entry fee. `Deposit` records the gross payment.
- Performance-fee activation uses the greater of the existing peak and the current
  price. The mark never decreases. A higher entry price after zero supply raises
  the mark before settlement, so new principal cannot become a fee-bearing gain.
- All four ERC-4626 maximum views return zero during a global pause.
- **Ruled 2026-10-06: the roll is constant-cost.** Each `rollOpenEpoch()` opens ONE epoch,
  at the first cutoff on the fixed grid past now, however long the vault sat idle. An
  idle stretch becomes one long window instead of a run of empty epochs, so no backlog
  can form and no entry point ever waits for one. Existing deadlines and fixed cadence
  stay intact; epoch indices stop tracking grid positions after an idle stretch, and
  nothing reads them that way. Settlement still processes one epoch per call.

The vault uses the lifecycle order required by `AGENTS.md`. The layout check covers
`VifiUSDC` and its storage base by default; other files can be supplied explicitly.
Existing storage fields retain their slots. New claim counters are appended.
Public `ViFiLens.bufferFloor()` remains as a deprecated alias for
`floatBufferFloor()`.

`make fund-float LP_VAULT=...` checks the **committed** broadcast record, RPC chain,
core binding, asset, and contract code before approval or deposit. A record of the
old float strategy is refused. `STRATEGY` and `check-strategy` remain deprecated
aliases. No new deployment is performed by these review fixes.

## Audit corrections (8 October 2026)

A security review of the merged vault (#204, #231) and #241, with a fizz fuzz campaign against
the real core, found two ways a share price could be struck on a state the 2026-09-27 ruling did
not price. Both are ruled and built here.

- **The vault seams refuse from inside a core door.** A contraction books `S_U` down before its
  `varqCallback` and burns the R behind it after. A read from that callback sees `C_U`, and so
  `nav()`, short by the whole exit, up to `C_U` itself. That state never survives a transaction,
  so `gamma` does not price it: a redeemer could strike `p_E` there for nothing (fizz reproduced
  a 0.9% transfer from redeemers to stayers at a 30 bps fee). `nav()` and `vaultLiquidity()` are
  `nonReentrantView` on the core's shared guard, and `reserveFloat`, `releaseFloat` and
  `accrueManagerFee` are `nonReentrant` with the other float doors. This is not a price gate: a
  completed trade's mark is still read live, as ruled on 2026-09-27.
- **Every deposit and strike marks first.** `deposit`, `mint` and `fulfillEpoch` refuse while the
  core reports an unbooked loss (the strike's 2026-10-06 rule, now the deposit's too), and
  otherwise run `VifiKeeper.markYield` before fees and price. A depositor can no longer buy in
  below a known loss or below an unbooked gain and then mark it, and a strike no longer leaves the
  batch's share of an unbooked gain with the stayers. The max views return zero while a loss is
  unbooked. The previews count the venue's whole unmarked gain, an upper bound on what the call's
  own mark books, so `previewDeposit` stays at most and `previewMint` at least what the call does.
  Because the mark opens a v4 lock, neither call can run inside another lock.

- **A deposit never pays someone else's claim.** With no shares outstanding, `liveNav()` saturates
  at zero and cannot tell an empty vault from one whose struck obligations and pending fees exceed
  `nav()`. A deposit into the second would make up the old redeemers' shortfall (fizz reproduced
  284.59 USDC paid for 2.85 USDC of value), so it refuses with `PriceUndefined`, and the max views
  are zero.
- **Fresh float funds a struck epoch first, fee or no fee.** `_settleFees` used to return before
  funding when no fee was pending, so with fees off a deposit left a waiting epoch unfunded until
  someone called `fund()`, and the float stayed open to deployment meanwhile.
- **The time fees.** The performance check runs on every accrual, not once per block, so a strike
  in the block of an earlier touch still charges the gain its own mark booked. Its base is the
  share price after the management fee comes off: canon charges the share-price gain and taxes no
  dollar twice (core-maths Remark 9). The sub-unit residue of the time fees carries to the next
  accrual in an appended `feeDustWad` slot, so a vault touched every few seconds still pays its
  management fee.

The bracket arithmetic behind keeping the no-gate ruling for completed trades, at canon's `gamma`
range: the parked fiat `Z_F` moves against the position mark, which caps the NAV drop from any
single expansion at about $3k per launch-sized currency, so a deposit bracket is unprofitable from
about 2 bps of `gamma` with the 25/25 vault fees, and a strike bracket from about `h * r * 1.1%`
(stayer share times batch share). The launch configs set `gamma = 0`, where the vault fees alone
carry the deposit case.

