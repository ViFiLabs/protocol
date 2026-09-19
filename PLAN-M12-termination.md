# M12 — the termination module

> **For agentic workers:** REQUIRED SUB-SKILL: use superpowers:test-driven-development. Steps use
> checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deliver termination whole — three doors, one process, three claims — so that a currency
that dies can also be collected from. #180 joined the milestone as Task 3b; see that task for why.

**Architecture:** Doors decide, the process executes, claims pay. Each door carries only its own
guard and funnels into one internal entry, `_runTermination`, which calls `TerminationLib.terminate`.
The mark sits on the two doors that fire while the protocol is solvent, never in the shared entry
(D98). Claim bodies live in `TerminationLib` (15 KB headroom) with thin
externals on `MetaVifi`, because the core has 2,799 B of margin.

**Spec:** [`DESIGN-termination.md`](DESIGN-termination.md), decisions D89–D98. Read it first; the
plan argues from it.

**Stacking:** branch `feat/termination-module`, based on `feat/governance-layer` (PR #172 head
`0db4804`). The PR targets `feat/governance-layer`, **not** `main`.

## Global constraints

- **Size gate.** `MetaVifi` must stay under 24,576 B. It is 21,777 B with 2,799 B of margin, and
  `MetaVifiHarness` carries ~115 B more and hits the wall first. Report the delta every task. If a
  task breaches, move that task's body into `TerminationLib` rather than trimming NatSpec.
- **Tests.** `RPC_BASE=https://mainnet.base.org RPC_BASE_SEPOLIA=https://sepolia.base.org forge test
  --isolate --threads 1`. A suite whose `setUp()` loses its fork reports one failure and hides the
  rest — re-run that suite alone before believing it. Baseline at branch point: **596 passed, 39
  suites**.
- **Errors are declared in `src/MetaVifi.sol`**, not a shared `Errors.sol`. This POC has no
  `src/utils/`; follow the file, not AGENTS.md §2.
- **Events have one admitted declaration site**, enforced by `tooling/check_event_surface.py` in
  pre-commit and both CI gates. Declare new events in the admitted interface only.
- **Every new state-changing external must be registered with the role matrix** in
  `test/GovernanceGates.t.sol`: either mapped to a role in `VifiGovernance`'s binder, or named in
  the deliberately-ungated set. A new unregistered external fails that test by construction — that
  is the test working.
- **No flash accounting exists.** There is no `unlock`, no `unlockCallback`, no transient storage.
  Claims are direct calls (D94).
- **Commit per task**, conventional commits, scope `core`. Stage by explicit path; never `git add -A`.
- **Fixtures and getters in the test snippets are indicative, not verified.** `_atTheDoor()` exists.
  `_live()`, `_belowTheta()`, `_backfillDepth()`, `_terminatedWithHolder()`, `_twoGuarantors()`,
  `_accrueFees()`, `_guarantorWithShares()` and the reads `currencyState`, `lockedDOf`, `valueAum`
  may not. Check before using; build what is missing inside the task that needs it, and say in the
  report which you added. The assertions are the specification — the helper names are not.

---

### Task 1: `_runTermination`, the shared entry

Extracts the touch behind one internal entry (D92). **No mark here** — see D98 as corrected: the
collateral door's precondition is the mark's refusal condition, so a mark inside the shared entry
would revert the forced door whenever it is open. The mark goes to the two solvent doors in Task 2.
No door changes yet.

**Files:**
- Modify: `src/MetaVifi.sol` — `terminate` body (~`:2137`), add `_runTermination`
- Test: `test/Termination.t.sol`

**Interfaces:**
- Consumes: `TerminationLib.terminate(poolManager, positionManager, c, id, aU, dMark(id))` returning `(vaultTake, newAU)`; `WaterfallLib.markYield(currencies, currencyIds, aycMarked, aU, usdc, adapter)` returning `(y, newAU)`
- Produces: `MetaVifi._runTermination(bytes32 id) internal returns (uint256 vaultTake)` — every door calls this and nothing else

- [ ] **Step 1: Write the failing test.** It pins the extraction only: one entry, and the write-back that must not be dropped.

```solidity
function test_runTermination_writesBackTheVaultTake() public {
    bytes32 id = _atTheDoor();
    uint256 floatBefore = metaVifi.aU();
    uint256 take = metaVifi.terminate(id);
    assertGt(take, 0, "no take reported");
    assertEq(metaVifi.aU(), floatBefore + take, "the take was dropped");
}
```

- [ ] **Step 2: Run it and watch it pass, then break it deliberately.** `RPC_BASE=... forge test --match-test test_runTermination_writesBackTheVaultTake -vv`. This one passes against today's code, because it pins behaviour the extraction must preserve. Drop the `aU =` write-back in your working copy, watch it fail, restore it. That is the regression it exists to catch.

- [ ] **Step 3: Implement.** Extract the body into `_runTermination`, with no mark:

```solidity
function _runTermination(bytes32 id) internal returns (uint256 vaultTake) {
    Currency storage c = _currency(id);
    (vaultTake, aU) = TerminationLib.terminate(poolManager, positionManager, c, id, aU, dMark(id));
}
```

`terminate` keeps both arms for now and its body becomes `return _runTermination(id);` after its
guard. **The `aU` write-back is the hazard `TerminationLib`'s header names — a dropped return
silently strands the whole vault take. It appears exactly once, here.**

- [ ] **Step 4: Run the test, then the whole suite.** This is a pure extraction: expect 597 green, with no behaviour change at all. If any assertion moves, stop — something was not a pure move.

- [ ] **Step 5: Report size**, then commit.

```bash
git add src/MetaVifi.sol test/Termination.t.sol
git commit -m "refactor(core): one entry for the touch, shared by every door"
```

---

### Task 2: split the doors — `declareTermination` and `_forceTermination`

The two-armed external becomes one governance door plus one internal collateral door fired from
the raise (D90, D93). It also places the mark (D98, option 1) and bounds the float against custody
(option 3), because the two together are what close the seniority race.

**Files:**
- Modify: `src/MetaVifi.sol` — rename `terminate`, add `onlyCuratorWithGuardianCosign`, add `_forceTermination`, call it from `realizeForLoss` (~`:1923`)
- Modify: `test/GovernanceGates.t.sol` — the ungated set and the matrix comment
- Test: `test/Termination.t.sol`, `test/Realization.t.sol`

**Interfaces:**
- Consumes: `MetaVifi._runTermination(bytes32)` from Task 1; `IVifiGovernance.isCurator(address)`; `cosignedAtOf[id]`
- Produces: `MetaVifi.declareTermination(bytes32 id) external returns (uint256 vaultTake)`; `MetaVifi._forceTermination(bytes32 id) internal`; modifier `onlyCuratorWithGuardianCosign(bytes32 id)`

- [ ] **Step 1: Write the failing tests.**

```solidity
function test_declareTermination_refusesWithoutACosign() public {
    bytes32 id = _live();
    vm.prank(curator);
    vm.expectRevert(abi.encodeWithSelector(MetaVifi.NotCosigned.selector, id));
    metaVifi.declareTermination(id);
}

function test_declareTermination_refusesANonCurator() public {
    bytes32 id = _live();
    vm.prank(guardian);
    metaVifi.cosignTermination(id);
    vm.prank(allocator);
    vm.expectRevert(abi.encodeWithSelector(MetaVifi.NotAuthorized.selector, allocator, MetaVifi.declareTermination.selector));
    metaVifi.declareTermination(id);
}

function test_realizeForLoss_closesWhatItCannotCover() public {
    bytes32 id = _atTheDoor();
    metaVifi.realizeForLoss();                       // the raise now finishes the job
    (,,,, bool terminated,) = metaVifi.currencyState(id);
    assertTrue(terminated, "raise left a currency it could not cover open");
}

function test_realizeForLoss_doesNotRevertWhenNoCurrencyIsDue() public {
    _live();
    metaVifi.realizeForLoss();                       // skip, never revert (D93)
}
```

- [ ] **Step 2: Run them and watch them fail.** `declareTermination` does not exist yet; the raise records a shortfall and closes nothing.

- [ ] **Step 3: Implement.** Rename the external, move its collateral arm into `_forceTermination`, and call that from the raise's per-currency loop:

```solidity
modifier onlyCuratorWithGuardianCosign(bytes32 id) {
    _onlyCuratorWithGuardianCosign(id);
    _;
}

function _onlyCuratorWithGuardianCosign(bytes32 id) internal view {
    if (cosignedAtOf[id] == 0) revert NotCosigned(id);
    if (!IVifiGovernance(i_governance).isCurator(msg.sender)) {
        revert NotAuthorized(msg.sender, msg.sig);
    }
}

function declareTermination(bytes32 id)
    external
    notTerminated(id)
    onlyCuratorWithGuardianCosign(id)
    returns (uint256 vaultTake)
{
    return _runTermination(id);
}

function _forceTermination(bytes32 id) internal {
    Currency storage c = _currency(id);
    if (c.terminated) return;                        // skip, never revert
    uint256 capacity = liquidCapacity(id);
    if (capacity != 0 && _realizationShare(capacity) <= capacity) return;
    _runTermination(id);
}
```

`isCurator` rather than `canCall` is deliberate: canon does not timelock this door, and `canCall`
would make it schedulable behind the Curator's execution delay. Same reasoning as the defend gate.

- [ ] **Step 4: Register the new externals with the role matrix.** `declareTermination` is gated by a modifier rather than the role table, so it joins the ungated set with a comment saying why — the same treatment `deployHubToHeadroom` already has. Without this the matrix fails, which is the test working.

- [ ] **Step 5: Place the mark on the two solvent doors.** `declareTermination` and (in Task 3) `enforceTermination` mark before calling `_runTermination`; `_forceTermination` does not, because `realizeForLoss` has already written the impairment down through `absorbStage(..., HubUsd)` as it raised. Under this split every governance-door test passes, which is the measured signal that the mark belongs where the protocol is solvent.

```solidity
function declareTermination(bytes32 id) external notTerminated(id) onlyCuratorWithGuardianCosign(id) returns (uint256 vaultTake) {
    (, aU) = WaterfallLib.markYield(currencies, currencyIds, aycMarked, aU, usdc, adapter);
    return _runTermination(id);
}
```

- [ ] **Step 6: Bound `maxDraw()` by custody.** The race D98 was reaching for is that the touch moves `aU` by the whole take while `maxDraw()` returns `aU` outright, so the float can leave with an unbooked take — post-touch it overstated `value(AUM)` roughly ninefold in the audited state. Bound it, and pin it:

```solidity
function test_maxDraw_neverExceedsCustody() public {
    bytes32 id = _atTheDoor();
    metaVifi.terminate(id);
    assertLe(metaVifi.maxDraw(), metaVifi.valueAum(), "float may exceed custody");
}
```

`DESIGN.md:948` records the old reassurance — "`availableWithdrawLimit` is bounded by `maxDraw() = aU`, and no swap moves `aU`" — true about swaps, silent about the touch. Update that line in the same commit, and expect the float strategy's suite to move with it.

- [ ] **Step 7: Run the suite.** Every existing caller of `terminate` moves to `declareTermination` or to the raise; expect edits across `Termination.t.sol`, `Realization.t.sol` and the float strategy tests. Report size, then commit.

```bash
git add src/MetaVifi.sol test/Termination.t.sol test/Realization.t.sol test/GovernanceGates.t.sol
git commit -m "feat(core)!: the forced and declared doors, the mark, and a float bounded by custody"
```

---

### Task 3: θ state and `enforceTermination`

The rule door (D90). θ is computed from book state; the breach timestamp is checkpointed; paused
time tolls the grace window.

**Files:**
- Modify: `src/MetaVifi.sol` — `thetaBreachedAt` and a pause-toll baseline per currency, `theta(id)` view, `enforceTermination`
- Modify: `config.toml` — `[termination] theta_min`, `grace_window`
- Modify: `script/helpers/Deploy.sol` — resolvers
- Test: `test/Termination.t.sol`

**Interfaces:**
- Consumes: `MetaVifi._runTermination(bytes32)`; the SSAMM book's rwa leg; `c.ft.totalSupply()` less the parked and pooled legs for `W_F`
- Produces: `MetaVifi.theta(bytes32 id) public view returns (uint256)`; `MetaVifi.enforceTermination(bytes32 id) external returns (uint256 vaultTake)`; `thetaBreachedAtOf[id]`

**The mark applies here too** (D98, option 1): `enforceTermination` marks before `_runTermination`, like the declared door.

**Provisional values, recorded as provisional.** θ_min and the grace window are unratified ⚑
addenda (`core-maths.md:540`, `overview:534`). Use `theta_min = 0.05e18`, the figure the sim
exercises, and `grace_window = 7 days`, inside compiled bounds `[0.01e18, 0.5e18]` and `[1 days,
30 days]`. **Flag both in the NatSpec and the config comment as awaiting the contracts sitting.**

- [ ] **Step 1: Write the failing tests.**

```solidity
function test_enforceTermination_refusesBeforeTheGraceWindow() public {
    bytes32 id = _belowTheta();                       // θ < θ_min, breach just checkpointed
    vm.expectRevert(abi.encodeWithSelector(MetaVifi.GraceWindowOpen.selector, id));
    metaVifi.enforceTermination(id);
}

function test_enforceTermination_isPermissionlessOnceDue() public {
    bytes32 id = _belowTheta();
    vm.warp(block.timestamp + 7 days + 1);
    vm.prank(address(0xBEEF));                        // no role whatsoever
    metaVifi.enforceTermination(id);
    (,,,, bool terminated,) = metaVifi.currencyState(id);
    assertTrue(terminated);
}

function test_enforceTermination_backfillCancelsIt() public {
    bytes32 id = _belowTheta();
    _backfillDepth(id);                               // θ recovers; checkpoint clears
    vm.warp(block.timestamp + 30 days);
    vm.expectRevert(abi.encodeWithSelector(MetaVifi.NotBreached.selector, id));
    metaVifi.enforceTermination(id);
}

function test_enforceTermination_pausedTimeTollsTheWindow() public {
    bytes32 id = _belowTheta();
    vm.prank(guardian);
    metaVifi.pause(false, id, 5 days);
    vm.warp(block.timestamp + 7 days + 1);            // elapsed, but 5 days of it was paused
    vm.expectRevert(abi.encodeWithSelector(MetaVifi.GraceWindowOpen.selector, id));
    metaVifi.enforceTermination(id);
}
```

- [ ] **Step 2: Run them and watch every one fail** — none of this state exists.

- [ ] **Step 3: Implement θ and the checkpoint.** θ is `rwa depth available to exiting holders / circulating claim`. Write `thetaBreachedAtOf[id]` at the first measured crossing and clear it on recovery; clearing resets both the grace clock and the pause-toll baseline. **Pending cooldowns are never consulted** — R4, 2026-07-28, superseding `core-maths`'s forecast form.

- [ ] **Step 4: Implement the door.**

```solidity
function enforceTermination(bytes32 id)
    external
    notTerminated(id)
    whenNotPaused(id)
    returns (uint256 vaultTake)
{
    uint256 breachedAt = thetaBreachedAtOf[id];
    if (breachedAt == 0) revert NotBreached(id);
    if (block.timestamp - breachedAt - pausedForOf[id] < i_graceWindow) revert GraceWindowOpen(id);
    return _runTermination(id);
}
```

- [ ] **Step 5: Run the suite, register the external with the role matrix as ungated, report size, commit.**

```bash
git add src/MetaVifi.sol config.toml script/helpers/Deploy.sol test/Termination.t.sol test/GovernanceGates.t.sol
git commit -m "feat(core): the enforced door, on a measured breach through its grace window"
```

---

### Task 3b: #180, the mark escalates instead of refusing

Pulled into this milestone after the plan was written, because the surface turned out small once
the refusal was read correctly and because the tests it inverts live in the two files Task 2
rewrote. `WaterfallLib.markYield`'s negative branch was never detecting a fault: it absorbs float,
`H_U`, `Q_U`, `S_U`, and when the buckets run out it hands off. The handler is `realizeForLoss`.
The choreography was mark-refuses, raise-unwinds, mark-books — three transactions with the
impairment unbooked in between.

**Files:**
- Modify: `src/lib/WaterfallLib.sol` — `markYield` returns `(y, newAU, shortfall)`
- Modify: `src/MetaVifi.sol` — `_raise` extracted, `markYield` escalates, `_runTermination` marks
- Modify: `DESIGN-termination.md` — D98
- Test: `test/Impairment.t.sol`, `test/Realization.t.sol`, `test/Termination.t.sol`

- [x] **The library reports and books what it took.** The watermark advances by what was actually
  absorbed, `marked - (residual - need)`, which is the old `marked - residual` generalized: the two
  agree wherever the stages covered the loss.
- [x] **The seam is in `MetaVifi`.** `realizeForLoss`'s body becomes an internal `_raise`, shared by
  the permissionless door and the escalating mark. The library does not call back into its caller:
  it is delegatecalled, so that would be a library re-entering its caller's surface.
- [x] **Past the raise it reports rather than reverts.** What no stage can absorb is past the whole
  Vault claim, which is canon's stage 4 (Beta) and stage 5 (the fiat write-down), neither built
  (#184). Reported through `Realized`'s `unmet` and the open gap.
- [x] **The mark moves into `_runTermination`**, ahead of the rate lock at all three doors (D98
  amended). It is the library call, not `markYield`, so a close inside a running raise cannot
  re-enter it.
- [x] **The refusal tests are inverted, not deleted**, each renamed to the behaviour it asserts.
  `ForcedRealizationRequired` is retired: nothing throws it.
- [x] **Case A and case B are pinned** — one call leaves the books square to a raw unit, and an
  impairment past the whole Vault claim reports 3,894.74 forever instead of reverting forever.

---

## GATE — before any claim lands

The claims divide by `lockedD`, and `lockedD` is `dMark(id) = pR + rho` read at the touch. `rho`
is a spot price on a hookless public pool, movable by a swap settled through v4's `mint` path,
which moves no tokens and so does not trip `CoreLib.assertRLocation`. Measured on one state:
`lockedD` +15.25%, written once and forever. **Do not start Task 4 until the mark is sound** —
either the mark derives from the position rather than spot, or the pool is gated. That fix is not
in this plan's scope; it precedes it.

---

### Task 4: `whenTerminated` and `claimFiat`

The senior claim (D91, D94).

**Files:**
- Modify: `src/MetaVifi.sol` — `whenTerminated` modifier, `claimFiat` external
- Modify: `src/lib/TerminationLib.sol` — the claim body
- Modify: `src/interfaces/IMetaVifi.sol` — the `Claimed` event, the one admitted surface
- Test: `test/Termination.t.sol`

**Interfaces:**
- Consumes: `c.lockedD`, `c.sU`, `c.ft`, **`c.rt`, `c.zR`**
- Produces: `MetaVifi.claimFiat(bytes32 id, uint256 fiatAmount) external returns (uint256 usdcOut)`; modifier `whenTerminated(bytes32 id)`

> **THE CLAIM BURNS R AS WELL AS FIAT, AND THE RATE IS NOT `lockedD`. Read this before Step 1.**
>
> An earlier version of this task said only "burn the caller's vFiat, pay `fiatAmount / lockedD`". That is wrong and it bricks the protocol on the first claim: dropping `sU` while `S_R` stands leaves `sU < S_R`, and `CoreLib.headroom` reverts `HeadroomNegative` — taking `navL()`, `cU(id)` and `WaterfallLib._absorbStage` with it, so the vault's share price and the whole loss ladder die together.
>
> **The rule.** A claim of `d_F` fiat pays `d_U = d_F / lockedD` dollars out of `sU` and MUST burn `d_R = d_F / P_R` of R, where `P_R` is the frozen protocol rate, equal to `lockedD - rho` at the touch.
>
> **Why, in one identity.** Post-touch `X_R = 0`, so `Z_R = S_R`, `S_F = W_F`, `sU == S_R`, and the entry's whole contribution to `navL` is `V_R(Z_R) = S_R * rho/D`. Burning at `P_R` is exactly rate-neutral — `(W_F - d_F) / (Z_R - d_F/P_R) = P_R` — so `P_R` never moves, `dMark` stays equal to `lockedD` forever, and the hundredth claimant is priced in the same frame as the first. Headroom, zero at the touch, becomes `d_F * (1/P_R - 1/D) = V_R(d_R)`: **each claim surfaces, as fresh headroom, exactly the `V_R` of the R it cancelled**, while the parked term falls by the same amount, so `navL` is constant claim by claim. At `W_F -> 0` the cumulative burn is `W_F/P_R = Z_R`, so R and fiat reach zero together and the Vault's whole residual has surfaced as dollars.
>
> **What burning at `lockedD` would do instead.** `sU` and `S_R` fall by the same amount, headroom stays pinned at zero and nothing ever surfaces; `navL` leaks on every claim; `P_R` drifts, so equal holders are paid unequally by order of arrival, which is what a write-once locked rate exists to prevent; and at the end `Z_R` is left over with no fiat to exercise against, stranded permanently, since canon admits only two doors for parked R and both are shut. Canon forbids the move directly, `core-maths.md:407`: "`Z_R` leaves only by exercise-with-fiat (neutral) or termination cancellation — no naked burn exists; a burn without exercise would reprice."
>
> **Which expression to use for `P_R`, and the open choice.** `pR(id)` is the live supply ratio `S_F/S_R`, is not manipulable by a swap, and is provably constant under the correct burn, so it is self-consistent. `lockedD - rho(id)` needs a live `slot0` read, which is exactly the surface #178 is about. **Prefer `pR(id)`** unless the implementer finds a reason not to, and record the reason either way.
>
> **The endpoint is #187.** The correct burn drives `S_R` to exactly zero on the last claim, and `pR` divides by `rt.totalSupply()`, so `navL()` panics protocol-wide there. #187 must land before or with this task; it is not an edge case, it is the normal terminal state of every fully-collected VFE.
>
> Derived and measured by `term-audit` against `3d9de52`.

- [ ] **Step 1: Write the failing tests.**

```solidity
function test_claimFiat_paysAtTheLockedRate() public {
    (bytes32 id, address holder, uint256 fiat) = _terminatedWithHolder();
    uint256 expected = (fiat * 1e18) / metaVifi.lockedDOf(id) / 1e12;   // WAD in, 6d out
    vm.prank(holder);
    uint256 out = metaVifi.claimFiat(id, fiat);
    assertEq(out, expected, "not the locked rate");
    assertEq(usdc.balanceOf(holder), out);
}

function test_claimFiat_conservesNavLAndDoesNotMoveTheRate() public {
    (bytes32 id, address holder, uint256 fiat) = _terminatedWithHolder();
    uint256 navBefore = metaVifi.navL();
    uint256 rateBefore = metaVifi.pR(id);
    vm.prank(holder);
    metaVifi.claimFiat(id, fiat / 2);
    // The claim surfaces V_R of the R it cancelled as headroom and drops the parked
    // mark by the same, so navL is flat. Off-by-a-raw-unit is the 6-dp floor, not drift.
    assertApproxEqAbs(metaVifi.navL(), navBefore, 1, "navL leaked on a claim");
    assertEq(metaVifi.pR(id), rateBefore, "the burn moved P_R, so arrival order now prices");
    assertEq(metaVifi.dMark(id), metaVifi.lockedDOf(id), "dMark walked away from the lock");
}

function test_claimFiat_refusesWhileActive() public {
    bytes32 id = _live();
    vm.expectRevert(abi.encodeWithSelector(MetaVifi.NotTerminated.selector, id));
    metaVifi.claimFiat(id, 1e18);
}

function test_claimFiat_isNotPauseGated() public {
    (bytes32 id, address holder, uint256 fiat) = _terminatedWithHolder();
    vm.prank(guardian);
    metaVifi.pause(true, bytes32(0), 7 days);
    vm.prank(holder);
    metaVifi.claimFiat(id, fiat);          // canon: the claim is not pause-gated
}

function test_claimFiat_cannotDrainPastTheEscrow() public {
    (bytes32 id, address holder,) = _terminatedWithHolder();
    vm.prank(holder);
    vm.expectRevert();
    metaVifi.claimFiat(id, type(uint256).max);
}
```

- [ ] **Step 2: Run them and watch them fail.**

- [ ] **Step 3: Implement.** Burn the caller's vFiat AND `fiatAmount / pR(id)` of R (see the box above — burning fiat alone bricks `navL` on the first claim), pay `fiatAmount / lockedD` in USDC floored to 6 decimals with the residue protocol-side, bounded by the remaining escrow. Decrement `c.zR` by the R burnt. Body in `TerminationLib`; the external is a thin `whenTerminated` wrapper.

- [ ] **Step 4: Run the suite, register as ungated in the matrix, report size, commit.**

```bash
git add src/MetaVifi.sol src/lib/TerminationLib.sol src/interfaces/IMetaVifi.sol test/Termination.t.sol test/GovernanceGates.t.sol
git commit -m "feat(core): the senior claim, at the rate the touch locked"
```

---

### Task 5: rent accounting and `claimRent`

The rent claim (D91, D95, D96). This task carries new accounting, not just a function.

**Files:**
- Modify: `src/MetaVifi.sol` — `rentPerShare` accumulator, `rentDebtOf`, `claimRent`
- Modify: `src/MetaVifi.sol` fee accrual site (~`:1176`, `c.bU += betaShare`) — accrue per share
- Test: `test/Fees.t.sol`, `test/Termination.t.sol`

**Interfaces:**
- Consumes: `SSAMMHook.shares(address)` and `totalShares`; `c.bU`
- Produces: `MetaVifi.claimRent(bytes32 id, address holder) external returns (uint256 usdcOut)`

- [ ] **Step 1: Write the failing tests.**

```solidity
function test_claimRent_paysProRataOfAccruedRent() public {
    (bytes32 id, address g1, address g2) = _twoGuarantors();   // 3:1 shares
    _accrueFees(id, 400e6);
    vm.prank(g1); uint256 a = metaVifi.claimRent(id, g1);
    vm.prank(g2); uint256 b = metaVifi.claimRent(id, g2);
    assertApproxEqAbs(a, 3 * b, 1, "not pro-rata");
}

function test_claimRent_isPermissionlessAndCreditsTheHolder() public {
    (bytes32 id, address g1,) = _twoGuarantors();
    _accrueFees(id, 100e6);
    vm.prank(address(0xBEEF));                       // a keeper claims for the holder
    uint256 out = metaVifi.claimRent(id, g1);
    assertEq(usdc.balanceOf(g1), out, "payout was redirected");
}

function test_claimRent_worksAfterTermination() public {
    (bytes32 id, address g1,) = _twoGuarantors();
    _accrueFees(id, 100e6);
    _terminate(id);
    vm.prank(g1);
    assertGt(metaVifi.claimRent(id, g1), 0, "residual rent unreachable");
}

function test_claimRent_doesNotPayTwice() public {
    (bytes32 id, address g1,) = _twoGuarantors();
    _accrueFees(id, 100e6);
    vm.prank(g1); metaVifi.claimRent(id, g1);
    vm.prank(g1); assertEq(metaVifi.claimRent(id, g1), 0, "double paid");
}
```

- [ ] **Step 2: Run them and watch them fail** — `rentPerShare` does not exist.

- [ ] **Step 3: Implement the accumulator.** At the fee accrual site, add `betaShare` to `bU` *and* to `rentPerShare` scaled by total shares. A holder's claim is `shares · rentPerShare − rentDebtOf[holder]`, and the debt rises to the full entitlement on payout. Guard `totalShares == 0`, where canon sweeps ownerless rent to the vault.

- [ ] **Step 4: Implement the external** with `whenNotPaused(id)` and **no lifecycle gate** — canon makes rent status-invariant.

- [ ] **Step 5: Run the suite, register as ungated, report size, commit.**

```bash
git add src/MetaVifi.sol test/Fees.t.sol test/Termination.t.sol test/GovernanceGates.t.sol
git commit -m "feat(core): rent accrues per share, and a holder can claim it"
```

---

### Task 6: `claimBook`

Names the path that already works (D97).

**Files:**
- Modify: `src/SSAMMHook.sol` — `claimBook`
- Test: `test/Ssamm.t.sol` (or the suite that covers the hook's shares)

**Interfaces:**
- Consumes: `SSAMMHook.shares`, `reserve0`, `reserve1`, the existing burn path
- Produces: `SSAMMHook.claimBook(uint256 sharesBurnt) external returns (uint256 amount0, uint256 amount1)`

- [ ] **Step 1: Write the failing test.**

```solidity
function test_claimBook_paysBothLegsProRataInKind() public {
    (address g, uint256 sh) = _guarantorWithShares();
    (uint256 r0, uint256 r1) = hook.reserves();
    uint256 total = hook.totalShares();
    vm.prank(g);
    (uint256 a0, uint256 a1) = hook.claimBook(sh);
    assertEq(a0, (r0 * sh) / total);
    assertEq(a1, (r1 * sh) / total);      // the rwa leg as it stands: no conversion, no make-whole
}
```

- [ ] **Step 2: Run it and watch it fail.**

- [ ] **Step 3: Implement** as a named wrapper over the existing burn path. It adds no capability: the same claim is already reachable through v4's position manager. The NatSpec must say that, and must say the rwa leg is delivered as it stands — canon's "no conversion, no make-whole, no valuation of the corpse token by the protocol".

- [ ] **Step 4: Run the suite, report size, commit.**

```bash
git add src/SSAMMHook.sol test/Ssamm.t.sol
git commit -m "feat(ssamm): name the Guarantor's in-kind claim on the book"
```

---

## Reporting

The PR body states: the size delta against 24,576 B, test counts before and after, which canon
ruling each contested line follows, and what this module does **not** close.

Two of the three originally listed here are now closed and the list is corrected rather than
deleted, so the record shows what moved: `maxDraw()`'s custody bound landed in `93f467f`, and
`markYield` escalates instead of reverting as of `1d28a93` (#180, Task 3b).

**What the module still does not close**, all filed:

- **#178** — the spot-read mark. `rho` is a one-block read on a hookless public vpAMM, and the
  exposure is unbounded upward: `D = P_R + rho`, so a `k`-fold skew moves `D` by `(k-1)*rho/D`.
  Predates this milestone and #172.
- **#189** — a momentary price wipes a standing θ breach, for about 212 wei. Live on this branch.
- **#184** — canon's absorption stages 4 (Beta) and 5 (the fiat write-down) do not exist, so an
  impairment past the whole Vault claim stays unbooked.
- **#190** — `claimFiat` is a fourth `_burn` site, so `WaterfallLib`'s proof that terminated
  entries are inert to the loss ladder is stale; the skip returns with the claims.
- **#187** landed with Task 4; **#185**, **#186** and **#191** are follow-ons that do not gate it.

**Byte budget, deferred by ruling.** `MetaVifi` is at 24,010 with 566 B spare and the harness at
448. The module's own libraries are nearly empty — `TerminationLib` has 18,043 B and
`WaterfallLib` 21,269 — while `_raise` (33 lines) and `enforceTermination` (29) still sit in the
core. Both are cold paths, so D82 does not bite and a library extraction costs nothing where it
matters. The shape is the #180 seam again: the library decides, the core effects, since a
delegatecalled library can read neither the core's immutables nor its internals. Deferred
deliberately, not overlooked; it is what #178's and #189's fixes will need room from.
