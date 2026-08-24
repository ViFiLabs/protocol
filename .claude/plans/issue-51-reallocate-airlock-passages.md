# Implementation plan: issue #51 - feat(ayc): reallocate batch over the airlock passages

Sources: `vificore-tech-spec.md` sections 3.7.4 (the passage set and the gate matrix), 3.10 (the
function-and-invariant write map), 5.1 (the two doors and the one checkpoint), 6.2.1
(`CurrencyParams`), 7.4 (the OQ-4 settings-class table, `3c3822ba`, with the defend-window row
added by `9cc8218`), 9.2 / 9.3 / 9.8 (Curator, Allocator, the compiled guardrails), 12 (EIP-170);
`core-maths.md` section 5.3 (the P7 / P8 rows, Definition 8, the routing discipline), 5.4 (the three
airlock boundaries), 5.5 (the mark and the impairment ladder), 8.1 (the recall rungs);
`vifiusdc-tech-spec.md` section 4 (the core boundary, declared complete);
`governance-tech-spec.md` sections 4.2 and 4.3 (the modifier set and the parameter regions).
Repo conventions: `AGENTS.md`.

Spec versions read: `vificore-tech-spec.md` and `core-maths.md` at `protocol_design_docs` `7fde01a`
(`origin/feat/add-overview-tech-spec`), `governance-tech-spec.md` at
`origin/feat/add-governance-tech-spec`, `vifiusdc-tech-spec.md` at
`origin/feat/add-vifiusdc-tech-spec`. `tech-spec/` does not exist on that repo's `main`.

Implementer: Codex. **All nine rulings are settled.** R2, R3, R4, R6, and R8 are marked
**RATIFIED UPSTREAM**: they are transcriptions of spec text (`9cc8218`, `31cdbce`, `7fde01a`), so
implement to the quoted page and raise rather than reinterpret. R1, R5, R7, and R9 are marked
**RATIFIED**: settled in review on 2026-08-24, with the reasoning retained because the PR will be
asked for it. Nothing in this plan is an open menu. Section 8 is the upstream record.

---

## 0. Branch and commit shape

Branch `feat/issue-51-reallocate-airlock`, cut from `main` at or after `98bb66b`. Verify
`git branch -vv` shows `[origin/feat/issue-51-reallocate-airlock]` before any push, never
`[origin/main]`.

1. `docs(core): plan for the reallocate batch over the airlock passages` (this file; seeds the draft PR)
2. `refactor(core): open the funding rule and the raisable gauge to the airlock`
3. `fix(ayc): DepthToHub is a ceiling, and the ladder consumes what it raised`
4. `feat(ayc): the four remaining airlock edges and the internal dispatcher`
5. `feat(ayc): the per-epoch window behind HubToHeadroom`
6. `feat(ayc): reallocate, the Allocator-gated batch over the gate matrix`
7. `test(ayc): the passage suite, the batch, and the preservation properties`
8. `chore(core): re-record the gas and size snapshots`

Commit 3 is the only one that changes the behaviour of landed code. Keep it separable so a mark
regression bisects to one commit.

---

## 1. What #51 owns, and what it does not

`Airlock.sol` today holds `mark`, `vent`, and `depthToHub` alone, and its header NatSpec says the
passage set is "PARTIAL BY DESIGN". #104 landed the `DepthToHub` internal edge early because the
mark's forced-realization stage needed P8 and #51 sat downstream of the mark through #49, which
was a cycle.

Spec 3.7.4 splits the surface in two, and the split is the shape of this ticket:

- `reallocate(Reallocation[] calldata moves)` is the **external** Allocator-gated batch.
- `_reallocate(passage, ccy, amount)` is the **internal** edge, "also reached by the impairment
  ladder (section 3.7.2), the recall, and genesis (section 7.1.1), so no or-core arm exists on the
  external gate".

#51 delivers: the four remaining internal edges, the dispatcher, the external batch, the gate
matrix, Curator escalation, and the per-epoch window.

#51 does not deliver: role wiring (#39), the pause storage and Guardian setter (#120; #51 lands the
gate as a seam, see R8), termination status writes (#54), `registerCurrency` and `_seedPool` (#36;
see R2), the M-2 cross-VFE policy struct (see R5), or the recall's rung 4 (see R9).

### Blocker status

| Blocker | State |
|---|---|
| EIP-170 headroom | **Cleared.** `main` carries `optimizer_runs = 200` (PR #141). ViFiCore is 18,513 B against 24,576, so 6,063 B spare. |
| #45 mark, #49 vent, #104 DepthToHub | **Cleared.** All closed. |
| Roles have no writer | Soft. R7 resolves it. |
| `deployEpochCap` has no writer | Soft. Same posture `vent` already takes for `params.rrMax`, seeded through `AirlockHarness`. |
| Five upstream spec gaps | **All cleared** in `9cc8218`, `31cdbce`, `7fde01a` (docs#147, docs#148). See section 8. R2, R3, R4, R6, R8 are now transcriptions rather than proposals. |

---

## 2. The write map (spec 3.10) - what each passage must re-establish

Transcribed from the direct-door table. Every cell is `●`, so every passage writes variables its
invariants bind and must leave them standing at lock close. No passage carries a `◐`.

| Function | I1 | I2 | I3 | I4 | I5 | I6 | I7 |
|---|---|---|---|---|---|---|---|
| `reallocate` `FloatToHub` / `HubToFloat` | ● | | | | | | ● |
| `reallocate` `HubToHeadroom` | ● | | | ● | | | |
| `reallocate` `HubToDepth` | ● | ● | ● | ● | ● | | |
| `reallocate` `DepthToHub` | ● | ● | ● | ● | ● | ● | |

Two readings that shape the code:

- **I6 binds `DepthToHub` alone**, not `HubToDepth`. Footnote 2 confirms the scope: "I6 is scoped
  to depth removal (the `DepthToHub` passage and the forced-realization ladder)". So
  `Valuations.checkRemovalBound` is called from the P8 edge and from nowhere else.
- **I7 binds the two float edges** because they write `aU`, which is a term of `M_U`. Both are
  `M_U`-neutral (`aU` and `eU` move together), so the seam is `checkGlobal`, whose body stays #81's.

`checkGlobal` already runs unconditionally at every close, so nothing new is needed for I7.

---

## 3. The five edges

All amounts 18d. Row notation is CM's `(ΔS_U, ΔS_R, ΔQ_U, ΔB_U, ΔH_U | ΔC_U, ΔE_U)`.

### 3.1 `FloatToHub` (CM 5.4, float leg)

```
s.aU  -= d
vfe.hU += d
vfe.eU += d
```

Row `(0, 0, 0, 0, +d | 0, +d)`. I1 holds because `hU` and `eU` move together. Precondition: R6.

### 3.2 `HubToFloat` (CM 5.4, float leg, mirror)

```
vfe.hU -= d
vfe.eU -= d
s.aU   += d
```

Precondition `hU >= amount`, named rather than left to a checked-math panic. This is the passage
the vent's NatSpec already points at ("the allocator later returns the hub balance to float").

### 3.3 `HubToHeadroom` (P6, CM 5.4)

```
vfe.hU -= d
vfe.sU += d
```

Row `(+d, 0, 0, 0, -d | +d, 0)`. `E_U`-neutral; `C_U = S_U - S_R` rises by `d`. I4 is unthreatened
(only `sU` grows). This is the one passage carrying the epoch cap and the Curator escalation.

### 3.4 `HubToDepth` (P7, CM 5.3) - the one piece of new mechanism

`mint-to-parked` then `balanced push`, in that order.

**Mint leg.** VARQ-expansion mechanics, funding-active, no fee (the row carries no `Q_U` or `B_U`
term, so `u` is not fee-adjusted):

```
require oR != 0                      // reuse Errors.VARQ__NoRate
dR = VARQ.issuance(vfe, u)           // u * lambda, the SAME funding rule expansion uses
dF = (u * vfe.oR) / WAD              // floored, mirroring VARQ.expansion

vfe.sU += u ;  vfe.hU -= u
vfe.sR += dR;  vfe.zR += dR
vfe.sF += dF;  vfe.zF += dF
```

Row `(+u, +u\lambda, 0, 0, -u | +u(1-\lambda), 0)`. `E_U` unchanged.

`issuance` must be the shared one. Its budget wall (`cU / (lambda - 1)`) is what keeps I4 standing
when `lambda > 1`, and its `tau_stale` clamp is what keeps a stale currency from minting subsidised
R. A second issuance path that drifts from the first takes I4 with it.

**Push leg.** The largest balanced slice, taken off the pool ratio directly (see R1):

```
q = min(dR, mulDiv(dF, xR, yF))      // 0 when xR == 0 or yF == 0 (see R2)
f = mulDiv(yF, q, xR)                // floored: the parked book keeps the residue

vfe.zR -= q; vfe.xR += q
vfe.zF -= f; vfe.yF += f
```

Supply-neutral, so no row of its own. `f <= dF` holds by construction on both arms and needs no
defensive require: when the R arm binds we are in CM's fiat-surplus state, which is exactly
`dF >= f`; when the fiat arm binds the two floors compose.

Identity check, all four verified by hand:

| | before | after |
|---|---|---|
| I1 | `eU = sU + qU + bU + hU` | `sU +u`, `hU -u`, sum unchanged |
| I2 | `sF = wF + yF + zF` | `sF +dF`, `yF +f`, `zF +dF -f` |
| I3 | `sR = xR + zR` | `sR +dR`, `xR +q`, `zR +dR -q` |
| I4 | `sU >= sR` | needs `cU >= u(lambda-1)`, which `issuance` bounds |

I5 needs no separate argument: with I2 and I3 standing, `_markedReserves` collapses to `sR`
identically, which is the cancellation `_coverageTolerance` already documents.

### 3.5 `DepthToHub` (P8) - landed, needs ceiling semantics

The R3-ruling form (spec 3.7.4): "the request is a ceiling: execution partial-fills to
`S^res_R` ... returns and emits the executed amount, and reverts only when nothing is removable".

`Airlock._raisable` is already that ceiling, verification walk included. The change is:

```
function depthToHub(s, ccy, r) internal returns (uint256 executed) {
    executed = Math.min(r, _raisable(vfe));
    require(executed != 0, Errors.AIRLOCK__NothingRemovable(ccy));
    ... existing body on `executed` ...
    s.checkRemovalBound(ccy);        // I6 seam, body stays #81's
}
```

**`_realize` must consume the return value.** It currently calls `depthToHub(s, ccy, draws[i])`
and then decrements `hU` and `eU` by `draws[i]`, trusting its own number. Once the edge caps
silently, a request above the raisable amount under-raises and over-writes-down, on the impairment
path. `_raisable` already gates the draws so `executed == draws[i]` today, which is exactly why this
would pass every current test and fail later.

`AIRLOCK__RemovalBoundExceeded` survives only if the inner strict form keeps it. If the ceiling
makes it unreachable, remove it in the same commit (AGENTS ripple discipline).

---

## 4. Rulings

### R1. The push leg computes its slice from `(xR, yF)`, never through a quantised `rho`, and its fiat budget is this call's mint alone

**RATIFIED (2026-08-24). Implement `q = min(dR, mulDiv(dF, xR, yF))`, `f = mulDiv(yF, q, xR)`, with
`dF` the fiat this call minted.**

CM writes `q = min(u\lambda, u O_R / \rho)`. Two transcriptions are wrong for different reasons.

Routing through `rho = mulDiv(yF, WAD, xR)` and then dividing **can compute `f > dF`**, spending
parked fiat this call never minted. `rho` floors down, so `dF * WAD / rho` overshoots the true
balanced quantity `dF * xR / yF`. Worked case, `xR = 3e18`, `yF = 1e18`, `dF = 1e18`:
`rho = 333333333333333333`, `q = 3000000000000000003` (3 wei above balanced), and
`f = 1000000000000000001`, one wei more fiat than the mint supplied. Taking the same quantity as
`mulDiv(dF, xR, yF)` floors once in the safe direction, so `f <= dF` holds on both arms by
construction and needs no defensive require. It is also one `mulDiv` instead of two.

An earlier draft of this ruling also claimed a `rho == 0` panic. **Withdrawn**, on two independent
grounds. The panic needs `xR > yF * 1e18`, a pool price of 1e-18 fiat per R. Balanced-only pool
operations preserve `rho` by construction, so it cannot drift there from any seeded start. It is
also out of reach by scope: ViFi serves emerging-market currencies, where fiat per USD sits well
above 1 (TTD near 6.8, BRL near 5.5, KES near 129, NGN near 1500), so `rho` rests far above 1
rather than near zero. Neither `rho == 0` nor even `xR > yF` arises for a supported currency, and
test vectors should stay in that range.

Substituting the whole parked book `zF` for `dF` is a **mechanism change, not a rounding fix**, and
must not be smuggled in on the strength of CM's prose ("the largest balanced slice the parked books
afford") over CM's formula. It changes the answer only in the fiat-bound regime
(`O_R^2 < \rho P_R`), which is precisely where CM says excess R stays parked. Accumulated fiat
widens the fiat arm, `q` climbs toward `u\lambda`, and the R that CM parks by design gets pushed into
the pool instead - draining the layer P8 drains first "because it sits one step from USD". It is not
unsound (a balanced slice preserves `rho` at any size), but it is unratified, it reintroduces the
case analysis CM's two-term `min` exists to dissolve, and it makes the result depend on parked-book
history rather than on `(u, lambda, O_R, rho)`.

Pre-existing `zF` therefore stays parked, where contraction dust (G-29) and P8 residue already rest.
It is not stranded: it counts in I2 and in `_markedReserves`, and P8's exercise leg spends it.

### R2. P7 stays total against an empty pool

**RATIFIED UPSTREAM (`7fde01a`, 2026-08-24, closing docs#148).** Implement to the page:

- CM 5.3, P7's new empty-pool boundary: "At `X_R = 0` the ratio `rho` is undefined, so the balanced
  push is zero and the entire mint stays parked; P7 does not revert and never opens a pool."
- vificore 3.7.4: "`HubToDepth` (P7) is total: it pushes only the balanced slice the live pool ratio
  admits, which is exactly zero against an empty pool, and does not revert, so it never opens a
  pool."

So: at `xR == 0` (or `yF == 0`), `q = 0` and `f = 0`, the whole mint rests parked, no revert. State
it in the passage NatSpec so an Allocator reading the event is not surprised by a deploy that moved
no depth.

**The genesis carve changed shape, and #51's scope shrank with it.** 7.1.1's genesis tree now reads
`vault leg: _reallocate: FloatToHub ∘ HubToHeadroom; then _seedPool(ρ = I_R) opens the vpAMM
(dedicated, not P7)`. The vault leg therefore needs **two** internal edges from this ticket, not the
three the #51 issue comment predicted. `_seedPool` is a distinct genesis step and belongs to #36;
its internal `X_R` / `Y_F` split at `rho = I_R` is docs#148's open sub-item and is explicitly not
improvised. Do not add a seed path to `Airlock`.

### R3. The defend window is a compiled constant (OQ-4 class **Dpt**); `CurrencyParams` stays three fields

**Recommendation: `uint64 internal constant ALLOCATOR_DEFEND_WINDOW_LENGTH = 1 days;` in `Airlock`,
classed **Dpt** under the section 7.4 settings table. Do not add a window field to
`CurrencyParams`.**

**Naming (ratified).** The window machinery takes the spec's own word for this spend: section 9.8
says "`HubToHeadroom` per-epoch **defend** spend at most 25% of the VFE's `E_U`" and 3.7.4 says
"large **defends** escalate to the Curator". `defend` is unambiguous where `deploy` is not, since
CM 5.3 also calls P7 a deploy. The `allocator` prefix carries the fact R4 settles: the Curator is
not bounded by any of it. `_LENGTH` separates the constant (a duration) from the stamp (an index).
The printed `CurrencyParams.deployEpochCap` is **not** renamed - `DataTypes.sol` transcribes printed
spec blocks verbatim, and a cosmetic rename is not worth a docs PR. The two verbs therefore coexist,
and the mitigation is one line of NatSpec on `deployEpochCap` naming the defend fields as its
accounting, so a reader lands on the connection.

**RATIFIED UPSTREAM (`9cc8218`, 2026-08-24, closing docs#147).** This is no longer a proposal. The
spec now carries the row and the enforcement-site definition, so Codex implements against the page
rather than against this ruling:

- Section 7.4 gains
  `` | `HubToHeadroom` defend window | section 3.7.4 (#147) | Dpt | `ALLOCATOR_DEFEND_WINDOW_LENGTH`, one compiled constant; the tunable is the per-currency `deployEpochCap` | recompile | ``
- Section 3.7.4's gate-matrix row reads "Allocator within the **per-defend-window** cap, Curator
  above it", with the precondition column "defend-window cap accounting
  (`ALLOCATOR_DEFEND_WINDOW_LENGTH`, 7.4)".
- Section 3.7.4 gains a prose paragraph defining the window as "the compiled clock over which an
  Allocator `HubToHeadroom` spend accumulates against the per-currency `deployEpochCap`".

**The class is ratified; the number is not.** The 7.4 row says "one compiled constant" with no
value, matching the exit-depth grace window row beside it. So `= 1 days` below is the
implementer's choice inside a ratified class, and it should be called out for review in the PR body
rather than treated as settled. The reasoning for 1 day: it is the floor of the only ratified range
in the neighbourhood ([1d, 30d]) and it makes `deployEpochCap` read as a daily defend budget, which
is the natural unit for a bot operator. A longer window is equally admissible and simply makes the
cap a monthly number.

The reasoning behind the class, retained because the PR will be asked for it: the cap and the window
are not independent knobs. With the window fixed, every effective defend rate stays reachable by
moving the cap alone, and the cap is already per-currency and Curator-tunable. A tunable window buys
no extra control and would cost a fourth `CurrencyParams` field, which 6.2.1 forecloses for cadence
policy ("the cross-VFE allocation policy ... is protocol-global: one singleton-level policy struct
... never a `CurrencyParams` field"). The core also could not have borrowed the vault's epoch:
`vifiusdc-tech-spec` section 4 declares its boundary a closed five-crossing list with no epoch read,
and every mutating crossing runs vault to core.

**Zero semantics: `deployEpochCap == 0` means the Allocator has no budget and `HubToHeadroom` is
Curator-only.** Nothing writes the field until #36, so every live currency is in that state today,
and the safe posture is the default posture rather than an accident.

Storage, appended to the `VFE` tail after `params` (append-only, and `CoreSlots` / `ViFiLens` derive
no offset that moves):

```solidity
/// @notice HubToHeadroom the Allocator has spent in the current defend window.
///         The Curator path never writes this (R4). // 18d
uint192 allocatorDefendedInWindow;
/// @notice The window that accumulator belongs to:
///         block.timestamp / ALLOCATOR_DEFEND_WINDOW_LENGTH.
uint64  allocatorDefendWindow;
```

One packed slot. There are free high bits in `oRTimestamp`'s and `thetaBreachedAt`'s slots that
would save it; do not use them - packing an unrelated accumulator into a named field's slot is a
lens trap for one slot's saving.

Note the boundary crossing in NatSpec: a fixed window admits `2 x cap` across a rollover. That is
what a per-window cap means, and the backstop is the compiled ceiling of spec 9.8
("`HubToHeadroom` per-epoch defend spend at most 25% of the VFE's `E_U`"), which is #48's to
compile. Do not engineer a rolling bucket for it.

### R4. Curator escalation does not accrue to the window

**RATIFIED UPSTREAM (`31cdbce`).** 3.7.4 now states it: "A Curator escalation above the cap does not
consume this budget; the accumulator counts Allocator spend only (governance 4.2)."

**Implement: `allocatorDefendedInWindow` has one writer, the Allocator path. A Curator move over
the cap executes and leaves the accumulator untouched.**

The reasoning, retained because a reviewer will ask. The accumulator measures Allocator discretion
spent, which
is exactly what the cap bounds. If a Curator escalation consumed it, a large supervised defend would
freeze routine top-ups for the rest of the window, which is operationally backwards: a currency under
defense needs more routine capacity, not less. It would also make "without limit" false in effect,
since the Curator's action would then limit the Allocator.

The alternative reading (the window is the currency's risk budget, so any spender consumes it) was
coherent, and `31cdbce` settled against it. No branch to leave open.

### R5. #51 enforces `deployEpochCap` only; the M-2 policy goes to governance

**RATIFIED (2026-08-24). Implement the per-currency `deployEpochCap` window named in the 3.7.4 gate
matrix. Do not build the cross-VFE policy.**

The issue's third task ("per-epoch rate limits enforced per configuration") reads as if it covers the
M-2 limit, but spec 6.2.1 is explicit: the Curator tilt `kappa`, the drift band `delta`, and the
reallocation rate-limit are "protocol-global: one singleton-level policy struct with its own Curator
setter", whose "printed shape and setter surface are owned by the governance spec
(governance-tech-spec section 4.3; docs #111)". It governs allocation targets, not passage gating,
and it has no storage home in `CoreStorage`.

Do not build a generic per-(ccy, passage) limiter to give it a future home either. That is
speculative infrastructure, and the four other passages carry no rate limit in the gate matrix.

### R6. `FloatToHub` enforces `aU >= amount` and nothing more

**RATIFIED UPSTREAM (`31cdbce`).** 3.7.4's precondition column for `FloatToHub` now reads:
"`aU >= amount`; net inflow is Allocator direction judgment, not a core reservation (#139)."

**Implement: a named require on the float balance, and nothing more.**

The reasoning, retained. The core cannot see stakers or unstakers: that is the vault's epoch queue,
and the boundary exposes no read of it. The only thing the core can prove is the float balance, and
enforcing more would fabricate a check the core cannot honour. This is the posture 9.5 takes for the
keeper class (D-I, "automation, not governance") and that 3.7.4 already takes for `HubToHeadroom`'s
escalation ("a D-I judgment call").

### R7. The gate matrix is built now against `s.roles`, with governance as the interim superuser

**RATIFIED (2026-08-24). Implement `_gateOf(passage, ccy, amount) -> DataTypes.Role` plus a
`_requireRole` that accepts the named role holder **or** `i_governance` while #39 is pending.**

Nothing in `src/` writes `s.roles` (verified by grep). The only privileged gate in the core is
`onlyGovernance`, whose own NatSpec calls itself an MVP stand-in. But the gate matrix and the
escalation are the substance of this ticket, and escalation needs two distinguishable identities to
mean anything - with one address it collapses into an amount check that proves nothing.

Flag `_requireRole` provisional in the same voice `listAdapter` already uses: "expected to be re-gated
when the governance specification lands". Add `seedRoles(address allocator, address curator)` to
`AirlockHarness`, matching the existing `seedParams` stand-in for `registerCurrency` /
`setCurrencyParams`. That exercises the real branch with no new external surface and no bytecode cost.

The matrix, per spec 3.7.4:

| Passage | Required role |
|---|---|
| `FloatToHub`, `HubToFloat`, `HubToDepth`, `DepthToHub` | Allocator |
| `HubToHeadroom`, cumulative within `deployEpochCap` | Allocator |
| `HubToHeadroom`, above the cap | Curator |

### R8. `whenNotPaused` AND `whenActive` per move; the pause lands as a seam

**RATIFIED UPSTREAM (`31cdbce`), and CHANGED by it.** The earlier ruling ("do not implement
`whenNotPaused`") is superseded.
3.7.4's dev comment now reads: "Slides USD along one airlock passage per move; **whenNotPaused and
whenActive per move's ccy**. `reallocate` is discretionary capital movement, so a pause halts it,
unlike the keeper trio (poke, mark, vent), which stays pause-exempt: it forces only
protocol-favorable transitions." So the gate is specified, and the keeper exemption is specified
with it, which also closes the question of why `mark` and `vent` carry no pause.

**Recommendation: both checks fire per move. `whenActive` reads `Status`; `whenNotPaused` is an
empty seam that #120 fills.**

`whenActive` is straightforward. `DataTypes.Status.Active` is ordinal 0 and nothing writes the
field, so the check passes on every currency today and is honest about the gate rather than leaving
a hole for #54 to find. Fold it with `_requireVFiat` into one per-move precondition.

`whenNotPaused` cannot be enforced yet: `pausedUntil` has a printed storage home (6.1 singleton, 6.2
per-VFE, #138) but neither field exists in `src/`, and #120 owns both plus the Guardian setter and
`isPaused()`. Two ways to bridge that, and the repo already picked one:

- **Seam (recommended).** `_requireNotPaused(ccy)` with an empty body and a NatSpec pointing at
  #120, called per move. This is exactly the pattern `Valuations.checkRemovalBound`,
  `checkStableRow`, and `checkGlobal` already use - the last of which is called unconditionally
  precisely "so float-only mutations cannot bypass it later". The call site exists and is greppable,
  so #120 fills a body instead of hunting call sites, and #51 appends no storage another ticket owns.
- **Append the two `pausedUntil` fields here.** Enforceable-looking but not actually enforcing
  anything (nothing sets them), and it takes storage layout decisions away from #120 for no gain.

Note in the PR body that the gate is a seam, so a reviewer does not read it as a live pause.

### R9. Recall rung 4 is out of scope, and the Airlock header must stop claiming it

**RATIFIED (2026-08-24). Scope out, and correct the header in the same commit.**

`Airlock.sol`'s header currently reads: "CM 5.9's rung 4 reuses the P5 row under recall
authorization, extended below `RR_max`; that extension is #51's too." Rung 4 (CM 8.1, the
`C_U` pull by `RR` levelling toward 1) has no `Passage` ordinal, no row in 3.7.4's gate matrix, and no
caller - the recall planner is unticketed. Building an authorised sub-`RR_max` harvest with nothing
to call it is dead code.

Rewrite the header to say the passage set is complete and rung 4 belongs to whichever ticket lands the
recall, rather than leaving a claim #51 does not honour.

---

## 5. The dispatcher and the external entry

### 5.1 Internal

```solidity
function reallocate(CoreStorage storage s, DataTypes.Passage p, bytes32 ccy, uint256 amount)
    internal returns (uint256 executed);
```

Named edges (`floatToHub`, `hubToFloat`, `hubToHeadroom`, `hubToDepth`, `depthToHub`) stay `internal`
so core-internal callers name the edge directly - `_realize` reads better as `depthToHub(...)` than as
an enum dispatch. The dispatcher exists for the external batch and returns `executed`, which equals
`amount` on every passage but P8.

`require(amount != 0, Errors.AIRLOCK__ZeroAmount())` sits in the dispatcher, once, rather than five
times.

### 5.2 External

```solidity
function reallocate(DataTypes.Reallocation[] calldata moves) external selfLock;
```

`selfLock` is the direct door (spec 5.1): it takes the lock itself and leaves through the same
close-assert, so I1 to I5 run once per touched currency over the whole batch. The array creates no
deltas (nothing crosses the custody boundary), so `NonzeroDeltaCount` stays zero and the close-assert
is satisfied by construction.

Per move, in order: the active-and-registered precondition, `_requireRole(_gateOf(...))`, the
dispatcher, `_touch(ccy)`, then `emit Reallocated(ccy, passage, executed)`. `TouchedCurrencies.add`
dedupes, so a batch over M currencies costs M identity checks regardless of the move count.

Emit the **executed** amount, not the requested one. `IViFiCore` already declares
`Reallocated(bytes32 indexed ccy, DataTypes.Passage passage, uint256 amount)`; it needs the
`reallocate` function declaration added beside it.

**No `minAmount` field.** The spec's struct is `{passage, ccy, amount}` and the Allocator is a trusted
role; a partial P8 fill followed by a move sized against it simply reverts on checked underflow, and
the batch is atomic. Considered and rejected; do not add a field the spec does not print.

---

## 6. Ripples into landed code

| Site | Change |
|---|---|
| `VARQ._issuance` | to `internal issuance` - P7's mint leg must share the funding rule |
| `Airlock._raisable` | to `internal` - it is already the P8 ceiling |
| `Airlock.depthToHub` | returns `executed`; caps at the ceiling; calls the I6 seam |
| `Airlock._realize` | consumes the return value instead of trusting `draws[i]` |
| `Valuations.checkRemovalBound` | first caller, from the P8 edge only (write map, footnote 2). Body stays #81's |
| `Errors.AIRLOCK__RemovalBoundExceeded` | keep only if the inner strict form still reaches it; otherwise remove |
| `Errors` | add `AIRLOCK__NothingRemovable`, `AIRLOCK__InsufficientHub`, `AIRLOCK__InsufficientFloat` |
| `Airlock.sol` header NatSpec | rewrite: the passage set is complete; rung 4 is not #51's (R9) |
| `ViFiCore.selfLock` NatSpec | drops `reallocate` from its list of future direct entries |
| `IViFiCore` | add the `reallocate` declaration |
| `DataTypes.CurrencyParams.deployEpochCap` | gains its first reader; NatSpec names `ALLOCATOR_DEFEND_WINDOW_LENGTH` and the two defend fields as its accounting, so the two verbs connect (R3) |
| `DataTypes.VFE` | two appended packed fields, `allocatorDefendedInWindow` and `allocatorDefendWindow` (R3) |
| `snapshots/` | re-record gas and size under the pinned profile, never from `debug` |

---

## 7. Tests

Against the issue's own three lines.

**Unit, each passage in isolation.** Extend `test/libraries/Airlock.t.sol`, seeding through
`AirlockHarness`:

- the three bucket edges: rows, the named preconditions, zero amounts
- P7: the mint row under `lambda < 1`, `lambda == 1`, `lambda > 1`; the budget wall holding I4; the
  `tau_stale` clamp; both push arms (R-bound and fiat-bound); the empty pool resting fully parked (R2)
- P8: exact fill, partial fill at the ceiling, `NothingRemovable` when the ceiling is zero, and the
  `_realize` path raising exactly what it writes down

**Core batch.** New `test/ViFiCoreReallocate.t.sol`:

- the gate matrix per passage, with `seedRoles` distinguishing Allocator from Curator (R7)
- escalation: Allocator refused above the cap, Curator accepted, the accumulator untouched by the
  Curator move (R4)
- window rollover: budget refreshed at `block.timestamp / ALLOCATOR_DEFEND_WINDOW_LENGTH + 1`
- `deployEpochCap == 0` is Curator-only (R3)
- a mid-batch revert rolls the whole array back
- a multi-currency batch closes with one checkpoint and the touched set deduped

**Fuzz, on the preservation properties.** `rho` and `P_R` across arbitrary P7 / P8 sequences; the
removal bound never crossed; I1 to I5 after any batch. Assert the **bound**, not a single sign: the
drift direction differs between push and pull (the push floors fiat into the parked book, the pull
floors it into the pool), so the property is `|rho' - rho|` within the flooring band.

**Vectors.** CM 5.3 Example 4 (the reference VFE, `Delta^max_R = x(500) = 16.67`,
`S^res_R = 83.33`) and the case already written into `_raisable`'s NatSpec (`P_R 18`, `rho 10`,
`Z_F 300`, `Z_R 0`, answer 37.5, the budget arm binding before the removal ceiling at 83.33). Those two
pin both arms of the branch.

**Bytecode.** `test_viFiCore_bytecodeSize` must stay under 24,576. Report the delta in the PR body:
the budget is 6,063 B and #36, #44, #54, and #81 all queue behind this ticket.

---

## 8. UPSTREAM: all five resolved

Every spec gap this ticket surfaced is ruled. Codex implements against the page, not against a
recommendation. Record, with the ruling and where it landed:

| # | Gap | Ruling | Landed | Ticket |
|---|---|---|---|---|
| 1 | The defend window had no settings class | Dpt, `ALLOCATOR_DEFEND_WINDOW_LENGTH`; 7.4 row plus the 3.7.4 enforcement-site definition. The value stays the implementer's, as for every Dpt row | `9cc8218` | docs#147 |
| 2 | `FloatToHub`'s "net-inflow gate" was not core-enforceable | precondition restated as "`aU >= amount`; net inflow is Allocator direction judgment, not a core reservation (#139)" | `31cdbce` | - |
| 3 | Was the genesis pool seed P7? | No. P7 is total, pushes zero against an empty pool, never opens one. Genesis opens the vpAMM at `rho = I_R` via a dedicated `_seedPool` (7.1.1) | `7fde01a` | docs#148 |
| 4 | Section 3.7 omitted `whenNotPaused` | `reallocate` now carries `whenNotPaused` and `whenActive` per move; the keeper trio stays pause-exempt and the NatSpec says why | `31cdbce` | - |
| 5 | Did Curator escalation consume the Allocator's budget? | No. "the accumulator counts Allocator spend only (governance 4.2)" | `31cdbce` | - |

Two consequences worth carrying into the PR body:

- **R8 changed**, from "no pause gate" to "both gates per move". The pause lands as a seam because
  #120 owns the storage. See R8.
- **#51's scope shrank.** 7.1.1's genesis vault leg is now `FloatToHub ∘ HubToHeadroom` plus
  `_seedPool`, so #36 needs two internal edges from this ticket rather than the three its comment
  predicted, and `_seedPool` is #36's. Its `X_R` / `Y_F` split at `rho = I_R` is docs#148's open
  sub-item, deliberately not improvised.
