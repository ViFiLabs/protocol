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

## 2. BLOCKER: there is no way to enumerate currencies

`CoreStorage` holds `mapping(bytes32 currencyId => VFE) vfes` and no list of ids. `sum_i` over
registered currencies is not expressible against current storage, so `nav()` cannot be written to
spec until an iterable registry exists.

**DECISION N2 - where the registry lands. Recommendation: add it in this ticket.** A
`bytes32[] currencyIds` appended to `CoreStorage` (storage is append-only per AGENTS section 2,
and ERC-7201 appends are offset-safe), written by `registerCurrency` when #36 lands. Rationale:
`nav()` is the first consumer, the field is three lines, and #36 landing first would have to
invent it anyway without a consumer to shape it. The alternative is to declare `nav()` blocked on
#36, which stalls a ticket whose actual content - the unit, the booked-not-balance rule, the
marks - is independent of registration.

Note in the field's NatSpec that it is append-only and never compacted: removing an id on
termination would break `nav()`'s enumeration contract and the section 3.8 cost analysis
(O(currencies), growing over the protocol's life).

Until #36 lands the array is empty, so `nav()` correctly returns `A_U` and every test in section 6
below is still meaningful.

---

## 3. BLOCKER: the section 3.8 prose contradicts the maths on AYC

Spec section 3.8 says `nav()` is "the float plus the vault's equity in every VFE, **AYC positions
at haircut**", and its cost bullet says "each `NAV_LP(i)` sums that VFE's seven buckets (section 8)
with its AYC positions at haircut".

`core-maths.md` section 7 defines `NAV_LP` as exactly the seven terms, with no AYC summand, and
Proposition 8 proves the escrow balance on that definition. Adding an eighth AYC term would
double-count: adapter value enters the buckets through `mark` (P4 books `+y` into `E_U`, `S_U`,
`C_U`), so the positions are already represented as claims. The two readings differ by the entire
AYC balance.

**Recommendation: implement Definition 11 as written (seven terms, no AYC), and raise the section
3.8 prose as a spec amendment.** `core-maths.md` self-declares as "the authority on pure
mathematics", and the double-count argument is decisive. This is the same class of finding as the
section 5 periphery comment on protocol_design_docs PR #98 and should be filed the same way,
before this PR leaves draft.

---

## 4. DECISION N1: the pinned return unit

The ticket's headline deliverable, and the spec does not state it. Spec 3.8 prints
`function nav() external view returns (uint256)`; `A_U` and every `NAV_LP` term is 18d
(`DataTypes` annotates `Dollars aU // 18d`); the vault prices deposits in 6d USDC.

**Recommendation: return `Dollars`, the 18d ledger domain.** Reasons: every summand is already
18d, so no scaling happens inside `nav()` and no rounding is introduced by the return; `Dollars`
erases to `uint256` in the ABI, so the printed signature is honoured; and the type makes the unit
unmistakable to the immutable vault reading it, which is precisely what "pinned exactly, frozen
with the ABI" asks for. The vault down-scales at its own boundary under the section 6.6
favor-the-protocol rule, where the residue routing is already specified.

Whichever way this is ruled, the NatSpec must state the unit, that the figure is booked value,
and that it is not a settlement price.

---

## 5. DECISION N3: rounding direction, and it is not a free choice

Both marks divide by `D`, so `nav()` rounds. Integer floor on each division understates `N`.

Understating `N` is not neutral: by Definition 11 a deposit of `d` mints `d * s / N` shares, so a
lower `N` mints **more** shares and dilutes existing holders; a higher `N` under-mints. The usual
"favor the protocol" heuristic does not resolve this, because the two sides of a NAV read are
depositors and existing holders, not user and protocol.

**Recommendation: floor every division, sum the floored terms, and document the direction and its
consequence at the ABI**, flagging the question to the vifiUSDC component spec, which owns share
pricing. Flooring is deterministic, monotone, and understates rather than overstates the vault's
claim, which is the safer error for a solvency figure. Do not silently pick the other direction:
the wei-level dilution is a real, if tiny, transfer between two classes of user.

Sum-then-divide is not available as an alternative: the seven terms have different denominators
only in the sense that `Q_U`, `C_U`, `H_U` are undivided while the four marks share `D`. Grouping
the four marked terms over a single division is arithmetically identical and cheaper, and reduces
the rounding sites from four to one:

```
marked = (Y_F + Z_F + (X_R + Z_R) * rho) / D
```

Confirm this against `core-maths.md` Corollary 1 (`V_P = 2 Y_F / D`) before adopting it, and pin
the equivalence in a test.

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

Storage harness: `test/utils/CoreStorageHarness.sol` already exists and is the natural place to
seed bucket values without registration.

---

## 10. Out of scope

- How the aggregate is maintained: caching, bounded currency count, adapter isolation - #37.
- The adapters and their valuations - #42.
- vifiUSDC's own pricing and the epoch settlement - separate component.
- The I1 to I10 assert bodies - #33.
- `registerCurrency`, which will write the registry this ticket adds - #36.

---

## 11. Risks to surface in the PR body

- The section 3.8 AYC discrepancy (section 3 above) needs a spec ruling; the implementation
  follows `core-maths.md` in the meantime and the number differs materially under the other
  reading.
- The registry field (section 2) is a storage-layout addition that #36 must write; if #36 lands
  first with a different shape, one of the two has to move.
- Rounding direction (section 5) has a real distributional consequence and is currently an
  implementation choice, not a specified one.
