# M11 — the governance layer

> **For agentic workers:** REQUIRED SUB-SKILL: use superpowers:test-driven-development.

**Goal:** Replace the single `deployer` gate with canon's five-role access model, renting the
machinery from OpenZeppelin's `AccessManager` and writing only what no library can hold.

**Spec:** [`DESIGN-governance.md`](DESIGN-governance.md), decisions D68–D88.

> **Superseded in part.** Task 1 below describes the first cut: the Owner as `ADMIN_ROLE`, a
> `minSetback()` override, four named predicates and a five-field `Delays`. A reassessment on
> 2026-09-16 replaced that shape — see D83 (separate Admin), D84 (`minSetback` inherited), D85
> (`Delays` is `{curator, grant}`), D86 (levers unsealed) and D87 (`isCurator` only). A review on
> 2026-09-17 then replaced the Curator's forced `ALLOCATOR_ROLE` with canon's
> `onlyAllocatorWithinCapOrCurator` gate on the defend — see D88. Where this plan and the design
> disagree, the design is current. The plan is kept as the record of what was first built.

## Why, and why now

Ten privileged entry points sit behind one immutable key (`MetaVifi.sol:348`), there is no
emergency stop, and no bound on what a compromised key may set. Canon has specified the answer
since 2026-07-02 (D-I) and the contracts have deferred it POC-wide ever since.

It is now because the POC became main. `ViFiCore` was scrapped (b379ea0) and the rented stack
landed through #151–#166, which means every governance issue in the tracker — #39, #46, #48,
#119, #120 — targets a contract that no longer exists. There is no sunk implementation to
protect: the governance surface starts empty, which is the cheapest moment to rent it.

## THE GATE

**`MetaVifi` stays under 24,576 B, and the delta is reported.** Measured margin at HEAD is
**4,806 bytes** (`MetaVifi` 19,770 B; `MetaVifiHarness` 19,885 B, which hits the wall first).
Note that `docs/extraction-spike.md:5`'s "+192 B" is that spike's pre-extraction baseline at
`a07d4bd`, not current state — M10 bought back 4,614 B after it was written.

So this is a gate with real room behind it. Report the delta, but do not contort the design,
skip NatSpec, or pre-emptively extract to save bytes. If the layer somehow does breach, writers
move into a linked library — the M10 lever, applied where the gas cost lands on rare governance
calls instead of a hot path. Never raise `optimizer_runs` to solve it.

**452 tests across 31 suites still pass** (verified green at HEAD; the "440 / 30" in
`docs/extraction-spike.md` is that spike's baseline, like the byte figure above).

The suite needs an archive RPC: `test/ForkFixture.sol:57` reads `RPC_BASE` and reverts rather
than skipping, by design, so a bare `forge test` reports failing setUps that are a missing fork
and not a regression. There is no `snapshots/` directory — the Makefile says the POC commits no
gas snapshots — so the `expansion` / `contraction` cost is measured directly, before and after,
rather than diffed against a committed baseline.

## Tasks

### Task 1 — `VifiGovernance`

`src/VifiGovernance.sol`, inheriting OZ `AccessManager` (D69).

- Five role constants: `OWNER_ROLE` = `ADMIN_ROLE` (0), `CURATOR_ROLE`, `ALLOCATOR_ROLE`,
  `GUARDIAN_ROLE`. Keeper is the absence of a gate — do not mint a role for it.
- Named views `owner()`, `curator()`, `allocator()`, `guardian()` so consumers read canon's
  roles rather than role ids. `MetaVifi` needs `curator()` for the defend-cap exemption.
- Override `expiration()` and `minSetback()` to return constructor immutables, each validated
  against a compiled range (D73, D77). `expiration` compiled max 7d; a zero value is what a
  missing TOML key parses to and must be refused.
- Constructor wires the four role holders and their execution delays, and sets the Guardian as
  role guardian for the Curator and Allocator roles — that is canon's veto (D72).

### Task 2 — the gate in `MetaVifi`

- Add `address internal immutable i_governance`, assigned in the constructor (which per
  AGENTS.md §2 is where immutables are assigned, with their validation).
- One internal `_requireCanCall()` calling `i_governance.canCall(msg.sender, address(this),
  msg.sig)` and reverting unless `immediate` (D70). **Do not inherit `AccessManaged`** — its
  `setAuthority` is the repointing vector D70 exists to avoid.
- Replace all ten `onlyDeployer` sites per the mapping table in the spec. `deployer` and
  `NotDeployer` are removed; `ViFiFactory.createCurrency`'s deployer check becomes the Curator
  gate.
- Preserve the one-shot clause on `setFloatStrategy` / `setFactory` / `setRouter`: Owner-gated
  and still once-only, so not even the Owner can rotate a bound pointer. That is #119's
  write-once binding.

Modifier ordering matters and the existing NatSpec at `:500-513` explains why: the current
sites put the check in the body, not a leading modifier, so a terminated currency reports
`Terminated` rather than the access error. Keep that ordering.

### Task 3 — pause

- `uint256 pausedUntil` (singleton) and `Currency.pausedUntil` (per-VFE), appended to the
  struct's end.
- `pause(bool isGlobal, bytes32 ccy, uint256 duration)`, Guardian-gated, clamping `duration` to
  the configured `pause_max` inside a compiled 7d ceiling.
- `isPaused()` and `isPaused(bytes32)`, expiry computed at read time.
- `whenNotPaused(ccy)` reverting when either deadline is in the future, applied per the spec's
  table. **The exemption set is load-bearing:** `markYield`, `realizeForLoss`,
  `convertExcessHeadroom` and `terminate`'s collateral arm must remain callable while paused.
- No unpause function: `pause(…, 0)` is early release, inside canon's `[0, 7d]` range.
- NatSpec at both this site and `MetaVifi:2275` must distinguish the Guardian pause from I2's
  funding-rule PAUSE clamp.

Closes #120.

### Task 4 — the co-sign and the governance door

- `Currency.cosignedAt`, written by `cosignTermination(bytes32 id)`, Guardian-gated. It does
  **not** expire (D76).
- `terminate` keeps its collateral guard unchanged and permissionless. When that guard does not
  hold, the call must be the Curator with a co-sign already recorded (D74, D75).
- **The co-sign guard stays in `MetaVifi.terminate`, beside the collateral guard.** An earlier
  draft of this bullet said the opposite and misread `src/lib/TerminationLib.sol:33-39`, which
  says guards stay with the door and the library holds only the effect: "`MetaVifi.terminate`
  keeps its guard and calls this; a second door adds its own guard and calls the same function."
  Moving it would also put a DELEGATECALL on *every* `terminate`, including the permissionless
  collateral door canon calls "mandatory and unvetoable" — ~2,500 gas on the unvetoable path to
  house a guard only the governance arm uses.
- Check the governance arm first and short-circuit, so the collateral path pays one extra SLOAD
  and no external call unless a co-sign exists. Every existing termination error keeps its exact
  shape.

A co-signed call from a non-Curator must revert, and the collateral arm must stay reachable by
anyone throughout — both are tests, not comments.

### Task 5 — caps and config

- `MAX_GAMMA` 1e18 → 5e16, keeping both rationales in the NatSpec (D78). `ViFiFactory` takes the
  configured `max_gamma` as a constructor immutable inside that compiled ceiling.
- `ChainlinkRateSource.maxAge` becomes a constructor argument, default 72h, compiled range
  [24h, 14d] (D79). The weekend-closure reasoning goes in the NatSpec — it is the whole point of
  the value.
- `ALLOCATOR_DEFEND_WINDOW_LENGTH` and the `Currency.defendSpent` / `defendWindowStart`
  accumulator. The Allocator's `deployHubToHeadroom` spend accumulates against 25% of `E_U`;
  the Curator's escalation passes the cap **and does not consume the accumulator**.
- `config.toml` gains `[governance]`, `[governance.delays]`, `[governance.windows]`, `[fees]`
  and `[oracle]`, plus the `[governance.todo]` index. Follow the file's existing voice: every
  key carries the reasoning, large integers are quoted decimal strings, and
  `Deploy.resolve*` refuses both a missing key (which parses as zero) and an out-of-range value.

### Task 6 — deploy wiring, minimum viable

`DeployVifi` constructs `VifiGovernance` from `[governance]` and passes it to `MetaVifi`. Nothing
more — the Safes and the Zodiac Delay modifier are the follow-up, and the spec's closing section
says what is not feature-parity until they exist.

### Task 7 — tests

`test/Governance.t.sol`, plus additions to the termination and airlock suites.

- **Role matrix, generated from the ABI**, not hand-written: every gated external × every role,
  asserting exactly one passes. A new ungated external should fail this test by construction.
  This is #39's stated acceptance criterion.
- **Rotation fuzz:** after `setRole`, the old holder loses every power in the same transaction.
- **Delay lifecycle:** schedule, revert when early, execute after the delay, expire past
  `expiration()`, and Guardian `cancel()` mid-window — canon's veto, tested as such.
- **Pause:** global vs per-VFE scope, read-time expiry, `pause(…, 0)` early release, the
  exemption set callable while paused, FT/RT transfers unaffected.
- **Co-sign:** Curator alone reverts; Guardian co-signs then Curator executes; co-signed
  non-Curator reverts; collateral arm permissionless throughout.
- **Caps:** γ above 5% refused at registration; pause duration above `pause_max` refused;
  constructor refusals for every config value outside its range, including zero.
- **Defend cap:** Allocator accumulates and reverts past 25% of `E_U`; Curator escalation passes
  and leaves the accumulator untouched.

## Issues

Closes #120 (Guardian pause state and `isPaused` view).

Answers, and requires rewriting from `ViFiCore` to `MetaVifi`: #39 (role wiring), #46 (timelock
modifier classes — largely dissolved by renting the queue), #48 (compiled guardrails), #17
(OQ-4 classes), #119 (non-rotatable vault binding, partially satisfied by the one-shot clause).

Does not touch, and each is named in `[governance.todo]` with its issue: #40, #44, #47, #51,
#82, #113, #115.

## Reporting

The PR body states: the size delta against 24,576 B, the gas diff on `expansion` and
`contraction`, which canon conflict each contested line follows and why (the spec's conflict
table), and the A2 objection on docs#111 as an open disagreement rather than a settled one.
