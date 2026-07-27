# Implementation plan: issue #34 - feat(core): nav() with a pinned return unit

Sources: `vificore-tech-spec.md` sections 3.8 (the one read that stays on the core), 6.1 and 6.2
(the storage the sum reads), 8 (the claimant partition); `core-maths.md` Definition 4 (valuation
functions), section 7 (the NAV block and Proposition 8), Definition 11 (vault shares and price).
Repo conventions: `AGENTS.md`.

Implementer: Codex. Items marked DECISION need a ruling before or during implementation.
Items marked BLOCKER must be resolved before `nav()` can return a correct number at all.

---

## 0. Branch and commit shape

Branch `feat/nav-pinned-unit`, cut from `main`. Verify `git branch -vv` shows
`[origin/feat/nav-pinned-unit]` before any push, never `[origin/main]`.

1. `docs(core): plan for nav() with a pinned return unit` (this file; seeds the draft PR)
2. `feat(core): currency registry for NAV enumeration` (only if DECISION N2 lands here)
3. `feat(core): valuation marks and the NAV_LP sum`
4. `feat(core): nav() on the core with its unit frozen at the ABI`
5. `test(core): nav unit pinning, booked-versus-balance, and neutrality properties`

---

## 1. What `nav()` must equal

Transcribed from `core-maths.md`, which is the authority on the mathematics. Every quantity below
is per-VFE except `A_U`.

**Definition 4 (valuation functions).** With the valuation denominator

```
D = S_F / S_R + Y_F / X_R = P_R + rho
```

the USD marks are

```
V_F(F_a) = F_a / D          V_R(R_a) = R_a * rho / D
```

where `P_R = S_F / S_R` is the redemption price and `rho = Y_F / X_R` the pool ratio. Both are
derived, never stored (spec 6.2: "Derived, never stored: cU, k, the rates, NAV_LP/NAV_L").

**Section 7 (the NAV block).**

```
NAV_LP = Q_U + C_U + H_U + V_R(X_R) + V_F(Y_F) + V_F(Z_F) + V_R(Z_R)
```

`C_U = S_U - S_R` is likewise derived, not a stored field.

**Definition 11 (vault NAV).**

```
N = A_U + sum_i NAV_LP(i)
```

That is the whole of what this ticket must return. `NAV_LP` deliberately excludes `B_U`,
`V_F(W_F)`, and `T_U` - those are the Beta, Fiat, and Manager claims, and Proposition 8
(`E_U = NAV_LP + B_U + NAV_U`) is what makes the partition exhaustive and disjoint. Including any
of them would double-count a senior claim into the junior tier.

Storage field names for each term (`DataTypes.VFE`): `qU`, `hU`, `sU`, `sR`, `sF`, `xR`, `yF`,
`zF`, `zR`; and `CoreStorage.aU` for the float.

---

## 2. RULED: the currency registry lands here

`CoreStorage` holds `mapping(bytes32 currencyId => VFE) vfes` and no list of ids, while section
3.8 requires that "`nav()` iterates every registered currency" - the spec mandates an iteration it
provides no storage for. Confirmed as a gap and approved (spec review, rulings 3).

Append `bytes32[] currencyIds` to `CoreStorage` under the section 6.5 namespace (storage is
append-only per AGENTS section 2, and ERC-7201 appends are offset-safe), with `registerCurrency`
as its writer when #36 lands.

Note in the field's NatSpec that it is append-only and never compacted: removing an id on
termination would break `nav()`'s enumeration contract and the section 3.8 cost analysis
(O(currencies), growing over the protocol's life).

Until #36 lands the array is empty, so `nav()` correctly returns `A_U` and every test in section 6
below is still meaningful.

**The paired currency-count bound.** The review pairs the array with the "enforced currency-count
bound" section 3.8 already names, since an unbounded array makes a hot-path read unbounded in gas.
Ownership splits three ways and should not be silently absorbed here: this ticket declares the
`MAX_CURRENCIES` constant and documents the contract; the enforcing `require` belongs to
`registerCurrency` (#36), which is the only writer; and the *value* is properly an output of
#37's DoS analysis, whose own motivation lists "a bounded currency count" as one of the candidate
maintenance strategies. Declaring it here with a provisional value and a comment naming #37 as
its ratifier keeps all three honest. Confirm that split before implementing.

---

## 3. RULED: seven terms, no AYC summand

Spec section 3.8 describes `nav()` as "the float plus the vault's equity in every VFE, **AYC
positions at haircut**", which reads as an eighth summand. `core-maths.md` section 7 defines
`NAV_LP` as exactly the seven terms, and Definition 11 fixes them further.

Ruled in favour of Definition 11 (spec review, rulings 1). The phrase is a statement about how AYC
value is valued *when booked*, not a term. Four arguments, the last decisive:

- Definition 11 says it outright: `N = A_U + sum_i NAV_LP(i)` "(booked values; marks fire on every
  touch, section 5.5)". `nav()` reports the ledger.
- AYC is the asset side, not the claim side. The singleton bound is `M_U <= value(USDC + AYC)`,
  and I7 is exactly that bound; an AYC term inside `nav()` would make I7 compare adapter value
  against itself and stop being a solvency check.
- The double count is confirmed at the mark: P4 books `y` as `E_U += y`, `S_U += y`, hence
  `C_U += y`, and `C_U` is one of the seven terms. The impairment ladder writes down
  `A_U -> H_U -> Q_U -> C_U`, all four already in `nav()`.
- Stage 1 of the signed mark absorbs loss against the slack `value(AUM) - M_U` "with no bucket
  entry at all". If `nav()` read live adapter value, that absorption would move the share price,
  contradicting stage 1, breaking the channel separation, and destroying Proposition 9's exact
  partition.

Implement the seven terms. The spec correction is owed on the docs side (vificore section 3.8's
docstring and enumeration bullet, and overview section 5), with suggested wording: "the seven
buckets, into which AYC value has already been booked at haircut by the section 5.5 mark." That
is a docs-repo change, not a task in this ticket.

---

## 4. RULED: the return unit is 18d

The vifiusdc spec carried a preference for a USDC-6 boundary ABI (OPEN-12). Ruled
as 18d for the NAV read with a carve-out: value-moving calls stay USDC-6, the read does not
(spec review, rulings 2). The reason is rounding direction, and it is stronger than the
symmetry argument this plan originally gave:

- Deposit prices `Δs = d·s/N`, so favouring existing holders wants `N` rounded **up**.
- Settlement prices `p_E = N/s`, so favouring remaining holders wants `N` rounded **down**.

One floored 6d view cannot serve both. A 6d floor understates `N` by up to a micro-dollar,
inflating `Δs` on the deposit path by roughly `1/N_6d` - about 1e6 wei-shares at a $1M NAV - which
the share-side floor does not reliably recover. Returning exact 18d transports no rounding across
the boundary and lets the vault round per use site.

Section 6.6's flooring rule does not apply here: it governs outgoing deltas with a residue kept
protocol-side, and `nav()` posts no delta and has no residue. A floor there would discard value in
the depositor's favour, against the policy direction.

Return `Dollars`, which erases to `uint256` at the ABI so the printed signature is honoured while
the type makes the unit unmistakable to the immutable vault reading it. Keep the name `nav()`;
`navUSDC` is misleading under an 18d return. The NatSpec must state the unit, that the figure is
booked value, and that it is not a settlement price.

Vault-side consequences (`pE = mulDiv(nav(), 1e18, totalShares)`, the `navUSDC` rename across the
specs, the `1e12` up-scale of `outstandingObligation` for OPEN-14's netting, closing OPEN-12) are
vifiusdc-side and land in that component, not here.

---

## 5. DECISION N3: the residual rounding inside the marks

The 18d ruling removes rounding at the *boundary*, but not inside `nav()`. Both marks divide by
`D`, so the four marked terms still round, and the ruling's own argument applies at wei scale:
flooring understates `N`, which mints more shares on deposit and favours the entrant.

The magnitude is different by orders of magnitude - wei per term rather than a micro-dollar of
`N` - so this is a documentation and test-tolerance question, not a design one.

**Recommendation: floor every division, sum the floored terms, and state the direction in the
NatSpec.** Flooring is deterministic and monotone, and understating is the safer error for a
solvency figure. Carry the resulting slack as the stated tolerance in the Proposition 8 test
(section 9) rather than asserting exact equality.

Grouping the four marked terms over a single division removes three of the four rounding sites and
is arithmetically identical:

```
marked = (Y_F + Z_F + (X_R + Z_R) * rho) / D
```

Confirm against `core-maths.md` Corollary 1 (`V_P = 2 Y_F / D`) before adopting it, and pin the
equivalence in a test.

---

## 6. DECISION N4: the zero-denominator edge

`D = S_F/S_R + Y_F/X_R` is undefined when `S_R = 0` or `X_R = 0`. Genesis guarantees both
positive (Proposition 7 asserts `S_R = X_R > 0`), but a terminated VFE after the balanced unwind
may hold zero reserves, and `nav()` iterates every registered currency regardless of status.

**Recommendation: define `NAV_LP = Q_U + C_U + H_U` when `X_R == 0 || S_R == 0`** - the marks are
zero on empty legs, so the buckets are the whole of the vault's equity there - and cover it with a
test. Reverting instead would let one terminated currency brick every vault deposit, which is the
DoS shape #37 exists to prevent, arriving early through a different door.

---

## 7. Implementation

### 7.1 `src/libraries/Valuations.sol`

Fill in alongside the existing `check` seam, following the file's stated receiver convention
(`CoreStorage` first, attached via `using Valuations for CoreStorage`, never `using ... for *`):

- `denominator(VFE storage) internal view returns (uint256 D)` - Definition 4.
- `navLP(VFE storage) internal view returns (Dollars)` - the seven terms, with the section 6 edge
  rule.
- `nav(CoreStorage storage) internal view returns (Dollars)` - `aU` plus the loop.

Loops use the plain readable form per AGENTS section 6; no hand-rolled `unchecked { ++i }`.

**How to compute the marks, because the obvious two forms are both wrong.** Definition 4 is a
ratio of ratios, and neither naive reading survives contact with 18d integers:

- `D = sF / sR + yF / xR` in plain integer division truncates each term. A currency whose
  `P_R < 1` (a fiat unit worth more than a dollar) collapses to zero and takes the whole mark
  with it. Any integer form of `D` must carry a WAD scale.
- The cancellation-free expansion from Corollary 1,
  `V_F(F_a) = F_a * S_R * X_R / (S_F * X_R + Y_F * S_R)`, is exact in rationals and overflows in
  `uint256`: three 18d quantities multiplied reach roughly `1e108` against a ceiling near
  `1.15e77`. It compiles, passes small-number tests, and reverts on realistic supplies.

Use OZ `Math.mulDiv` (512-bit intermediate) for the marks, available under the existing
`@openzeppelin/` remapping and admissible as an OZ utility rather than a new math library
(AGENTS section 0). Compute `D` once per VFE at WAD scale, then apply each mark through `mulDiv`
so no intermediate product is materialised at full width. Pin the chosen form against
`core-maths.md` Example 2 (`D = 28`, `V_F(Y_F) = 1000/28 = 35.71`) in a test, and add a
boundary case at supplies large enough that the overflowing form would have reverted, so the
regression is caught if someone later "simplifies" it back.

### 7.2 `src/ViFiCore.sol` and `src/interfaces/IViFiCore.sol`

`function nav() external view returns (Dollars)` on the core, delegating to
`_coreStorage().nav()`, declared on the interface with the dense NatSpec AGENTS section 5 requires
for a risky return: the unit, the booked-value semantics, the rounding direction, the O(currencies)
cost, and an explicit warning that it is a valuation and not a bulk exercise price (the Slippage
Wall, `core-maths.md` Proposition 6, is exactly the statement that draining the supply realizes
strictly less than its mark).

Place it in the getter block at the bottom, per the lifecycle ordering rule.

### 7.3 No new events

Per #29, `src/interfaces/IViFiCore.sol` is the single event declaration site and `nav()` is a
view: it declares and emits nothing. `make lint-events` must stay green.

---

## 8. Task 2, read literally: no balance reads

Every summand resolves from `CoreStorage`. There must be no `IERC20.balanceOf`, no
`address(this).balance`, and no adapter call anywhere under `nav()`. The property the ticket wants
is that a direct USDC donation to the core cannot move the figure, and it follows structurally
from storage-only derivation rather than from a guard.

Note the distinction from task 3, which is not a contradiction: I7 (the custody bound,
`USDC.balanceOf(core) + sum valuationInUSDC(adapter) >= M_U`) **does** read a balance by design.
I7 asserts that custody covers the booked liability; `nav()` reports the booked figure. One reads
the world, the other reads the ledger, and the checkpoint compares them.

**Scope note on task 3.** The I1 to I10 suite is #33 and the adapter interface is #42, so this
ticket cannot land the I7 assertion itself. What it can and should land: `nav()`'s components
expressed so that I7 and Proposition 8 are checkable against them, and a comment at the `check`
seam naming which of nav's terms I7 will bind. Say so explicitly in the PR rather than leaving
the checkbox ambiguous.

---

## 9. Testing

Per the issue, plus what the maths makes available:

- **Unit, unit-pinning**: a known ledger state produces a known 18d figure; assert the exact
  integer, not an approximation.
- **Unit, booked versus balance**: `deal` USDC to the core, or transfer it in directly, and assert
  `nav()` is unchanged. This is the ticket's headline test.
- **Unit, empty protocol**: with no currencies registered, `nav() == aU`.
- **Unit, zero-denominator**: a VFE with `xR == 0` returns its bucket sum rather than reverting.
- **Property, neutral reclassification**: `nav()` is invariant across every move that only
  reclassifies USD within the Vault claim - the `FloatToHub`, `HubToFloat`, `HubToHeadroom`
  passages, and `vent` (spec 3.7.3 calls it explicitly `P_R`- and coverage-neutral). Exercise in
  the stateful harness once those land; until then, drive the buckets directly through a storage
  harness and assert the sum holds.
- **Property, Proposition 8**: `NAV_LP + B_U + V_F(W_F) == E_U` per VFE, within the documented
  rounding tolerance. This is the strongest available check that the seven terms were transcribed
  correctly, and it is worth having even though `V_F(W_F)` is not part of `nav()`.
- **Differential**: `core-maths.md` Example 6 gives a fully worked reference VFE
  (`NAV_LP = 2 + 5 + 3 + 71.43 + 10.71 = 92.14`, `NAV_U = 17.86`, balance `= 111 = E_U`). Pin it
  as a fixture. It is the cheapest possible guard against a sign or term error.
- **Gas**: `vm.snapshotGasLastCall` on `nav()` at zero, one, and several currencies, so #37 has a
  baseline to improve against.

**Harness gap: nothing can call `nav()` yet.** `test/utils/CoreStorageHarness.sol` has the
`seedVfe` / `seedSingleton` bodies these tests need, but it extends `ViFiCoreStorage` - a storage
base with no core functions, so it cannot expose `nav()`. `test/utils/LockHarness.sol` is a real
`ViFiCore` subclass but seeds only `config.fiatProxy`.

Close it the cheaper way: extend `LockHarness` with bucket and float seeding lifted from
`CoreStorageHarness`, rather than adding a third harness. Both already write the same namespaced
storage, so the bodies port directly, and the `Deployers` ladder keeps one core-shaped harness
instead of two. If `LockHarness` is judged to be doing too much by then, a `NavHarness is ViFiCore`
with the same borrowed bodies is the fallback.

---

## 10. Out of scope

- How the aggregate is maintained: caching, bounded currency count, adapter isolation - #37.
- The adapters and their valuations - #42.
- vifiUSDC's own pricing and the epoch settlement - separate component.
- The I1 to I10 assert bodies - #33.
- `registerCurrency`, which will write the registry this ticket adds - #36.

---

## 11. Risks to surface in the PR body

- The registry field (section 2) is a storage-layout addition that #36 must write; if #36 lands
  first with a different shape, one of the two has to move. Its paired currency-count bound spans
  three tickets and needs the split in section 2 confirmed.
- The section 3.8 and overview section 5 wording is now known to be wrong as written (section 3).
  The code follows Definition 11; the docs correction is owed on the design-docs side and should
  be filed so the next reader does not re-derive the same double-count.
- Residual mark rounding (section 5) is an implementation choice with a wei-scale distributional
  effect, documented rather than specified.
