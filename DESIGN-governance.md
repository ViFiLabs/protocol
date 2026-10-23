# Governance — the rented access layer

*Extends [`DESIGN.md`](DESIGN.md). Decisions continue at D68.*

## Why

Every privileged action on `MetaVifi` is gated on one immutable `deployer` address
(`MetaVifi.sol:348`), and its own NatSpec says so plainly: "IT IS `deployer`, AN IMMUTABLE, AND
NOT AN OWNER ROLE" (`:514`). That was deliberate — RBAC was deferred POC-wide — but it leaves
ten privileged entry points behind a single key, no emergency stop, and no bound on what a
compromised key may set.

Canon's answer is five roles, one timelock-and-veto shape, and a cap table compiled into the
contract (`architecture-map.md` D-I/D-J/G-48, `mechanism-mechanics/governance.md`). The
question this milestone answers is how much of that we write.

**The answer is: almost none of it.** OpenZeppelin's `AccessManager` already implements
scheduling, per-role execution delays, cancellation and role guardians. Canon's admission
timelock is its execution delay; canon's Guardian veto is its `cancel()`; canon's 1-day
execution window is its `expiration()`, overridable. What remains ours is the part no library
can hold: the per-VFE pause, the state-relative Allocator cap, and the cap clamps.

A note on the byte budget, because an earlier draft of this document got it wrong. M10 bought
back 4,614 B, leaving `MetaVifi` at **19,770 B with 4,806 B of margin** (measured, `forge build
--sizes`, `[profile.default]`). The "+192 B" in `docs/extraction-spike.md:5` is that spike's
*pre-extraction* baseline at `a07d4bd` and is not current state. So renting is a choice on its
merits, not a move forced by the wall — an in-core layer would fit today. The merits are below.

## Decisions

| # | Decision | Why |
|---|---|---|
| D68 | Governance is a **separate contract, `VifiGovernance`**, not a module inside `MetaVifi` | Not a size necessity — there are 4,806 B of margin and an in-core layer would fit. It is a rent-over-build choice: the machinery is audited and unmodified, the first-party audit surface stays small, and one role store serves both `MetaVifi` and a future vault without a second appointment path to keep in sync. Canon sanctions the shape: the vifiUSDC spec discussion names "a future vifiRole contract if EIP-170 forces it", and the governance spec calls relocating the role store "an EIP-170 (bytecode-size) trade" and "the escape hatch if the core approaches the 24,576-byte limit". We are taking the hatch early, while it is cheap, rather than under duress later. The price is a cross-contract read on each governed call — rare by construction, and never on a user path (D71) |
| D69 | `VifiGovernance` **is** OZ `AccessManager` (inherits it), with a thin veneer | The rent-don't-build thesis applied to governance. `AccessManager` holds the machinery canon describes — `schedule`/`execute`/`cancel`, per-role execution delays, grant delays, role guardians — audited and unmodified. The veneer is the role-id constants and one predicate, `isCurator` (D87); the role topology is D83 |
| D70 | `MetaVifi` is **NOT** `AccessManaged`. It holds an immutable `i_governance` and calls `canCall` | Verified in `AccessManager.sol:146-149`: when the caller is the manager mid-`execute`, `canCall` returns `immediate = true`. So a plain `require(immediate)` handles both the instant path and the scheduled-delay path, with no `consumeScheduledOp` handshake. Critically it also avoids `AccessManaged.setAuthority`, which would let an admin repoint the whole governance layer — an upgrade-shaped power that contradicts D-J |
| D71 | The **pause flag stays in `MetaVifi` storage**, and is the one thing not rented | The load-bearing reason is **scope, not gas**: `AccessManager.setTargetClosed` is per-*contract*, so it cannot express "this VFE and no other", and it never auto-expires. Canon needs both. The gas is secondary, and the two figures an earlier draft cited — "+1,211 gas, +3.1%" — measure a different quantity from ours and cannot be compared to it. They come from a synthetic five-variant benchmark whose `expansion` stub cost 38,757 gas, and they are the *rent premium* on that stub: local flag versus external flag. Our figure answers a different question — no pause at all versus a two-scope pause — and is **+4,369 gas, +1.61% on `expansion`**, which is two cold SLOADs plus a mapping hash, the irreducible price of scoping a pause per VFE. Renting would not replace that cost; it would add its own premium on top while still failing to express the scope. Total M11 cost on the hot path is +4,821 (+1.78%) on `expansion` and +4,677 (+1.63%) on `contraction`. Role checks run on rare governance calls and can afford a cross-contract read; `whenNotPaused` runs on every user operation. Never a bytecode argument, so unaffected by the margin correction above |
| D72 | Canon's **admission delay and Guardian veto window collapse into one number**: the Curator's execution delay | They are two rows in canon (`vificore` §7.4, both class Gov) because canon assumed an in-core pending store with an explicit veto window. With the queue rented, `cancel()` is available for the whole scheduled period, so the delay *is* the veto window. One config value, not two |
| D73 | The **1-day execution window is `expiration()` overridden**, not a pending-row store | `AccessManager.expiration()` is `public view virtual`, defaulting to 1 week. Overriding it gives canon's `validAt..validAt+1d` (#149) for free. This is the single largest piece of avoided construction: the whole `submitAction` / pending-row / staleness design becomes a constructor argument |
| D81 | **Appointing is not acting.** Neither the Admin nor the Owner passes a Curator- or Allocator-gated door without first being granted that role | `AccessManager`'s behaviour, verified: `hasRole` is plain membership with no admin fallthrough. It matches the half of canon's Owner row that still applies, "holds no operational power". The other half, "the root of the appointment tree", no longer describes the Owner: under D83 the Admin is the root. An earlier draft overstated this as a separation. It is only as strong as the grant delay: a self-appointment is visible, but it waits `grant` and nothing longer, and with `grant = 0` it is a single instant transaction. Refined by D83, which splits appointment from structure |
| D74 | Canon's **`onlyCuratorWithGuardianCosign` is two calls on existing surfaces**, not a sixth role | Canon's role set is five and contains no "terminator" (zero corpus hits). The co-sign is a gate, not a principal: `modifier onlyCuratorWithGuardianCosign(bytes32 ccy)` (vificore-tech-spec section 2.3). The Guardian records a co-sign; the Curator then calls `terminate`. Modelling it as one 2-of-2 Safe would invent a principal canon does not name and hide *which* two roles acted |
| D75 | The **governance door reuses `terminate`**, as a second arm beside the collateral door, **superseded by [DESIGN-termination.md](DESIGN-termination.md) D89-D93** | `TerminationLib`'s own header states the shape: "`MetaVifi.terminate` keeps its guard and calls this; a second door adds its own guard and calls the same function, which is what stops the terminal effect from being written twice." The collateral arm stays permissionless and pause-exempt — canon calls it "mandatory and unvetoable" |
| D76 | A recorded co-sign **does not expire** | User ruling, 2026-09-16. The hazard it accepts — a co-sign recorded today spent a year later by a key compromised in between — is filed as an open question on docs PR #111 rather than resolved here |
| D77 | Every governance time value is **config inside a compiled range**, not a compiled constant | Canon classes several of these Dpt (recompile to change), but that classification assumed an in-core store. The repo already has the better pattern: `susds_max_premium_bps` is a config value inside a compiled `SUSDS_MAX_PREMIUM_BPS` outer range. Config may tighten, never loosen, which preserves canon's "over-cap configurations are unrepresentable" without forcing a recompile to retune a testnet |
| D78 | `MAX_GAMMA` tightens from **1e18 to 5e16** (5%) | Canon's γ_max is 5% (G-48, ratified 2026-07-04). Today's 1e18 is an *arithmetic* guard, not a policy one — its NatSpec says both bounds "GUARD AN UNDERFLOW RATHER THAN A POLICY". The policy bound subsumes the arithmetic one, and the NatSpec must keep both rationales so a later reader cannot relax it back toward 1e18 without realising what else they are holding |
| D79 | `ChainlinkRateSource.maxAge` moves to config, **default 72h**, compiled range [24h, 14d], **superseded by [DESIGN.md](DESIGN.md) D104** | It is canon's `τ_stale`, class Rnt. Today's hardcoded `2 days` is a latent bug: NGN is non-G12 and the forex market closes ~49 hours each weekend, so a legitimately stale-but-correct feed breaches 48h every weekend. Canon's 72h default clears it |
| D80 | Where canon contradicts itself, **the latest ruling wins**, regardless of which document holds it | User ruling, 2026-09-16, refining an earlier "map over tech-spec" instruction. Applied per-conflict in the table below |
| D83 | **A separate Admin holds structure; the Owner only appoints.** Admin is `ADMIN_ROLE`. Owner is its own role id. Role admins: Owner ← Admin, Curator ← Owner, Allocator ← Owner, Guardian ← Admin | User ruling, 2026-09-16, departing from canon's five-role model and recorded on docs#111. Inheriting `AccessManager` puts structural levers on `ADMIN_ROLE` — `setRoleAdmin`, `setRoleGuardian`, `setTargetFunctionRole`, `setTargetClosed`, `setTargetAdminDelay`, `updateAuthority`, `setGrantDelay` — none of which canon gives its Owner. Rather than seal them (rejected, D86), they move to a role that is not the appointer. **The Guardian sits under the Admin, not the Owner**, because revocation is instant: `_revokeRole` deletes membership outright, so an Owner administering the Guardian could remove both the pause and the veto in one transaction. The three one-shot pointer binders are structural wiring and map to the Admin, which leaves the Owner no door on `MetaVifi` at all — its whole power is appointing and revoking the Curator and Allocator. *(Amended 2026-10-06, #239: the Owner now has exactly one door on the core, `collectManagerFee`, collecting the manager purse that its vifiUSDC fees (#230) fill. Amended again 2026-10-08: the Owner names the recipient, `collectManagerFee(to, amount)`, departing from the 2026-09-29 "collects to itself" ruling. A call relayed through `VifiGovernance.execute`, the only path once `OWNER_ROLE` carries an execution delay, reaches the core with `msg.sender` the manager itself, so paying the caller would strand the purse in `VifiGovernance`; `AccessManager` exposes no executor to pay instead.)* **The Admin cannot appoint a Curator or Allocator directly**: those roles are administered by the Owner, so the Admin is refused unless it first grants itself `OWNER_ROLE`, which waits the grant delay, or rewires the role admin with `setRoleAdmin`, which does not. **This departs from D74's own reasoning.** D74 rejected a 2-of-2 Safe because it invents a principal canon does not name, and the Admin is exactly such a principal; the difference is that this one is a recorded ruling against canon, not a modelling convenience. It also moved the deploy signer: every call `DeployVifi` sends is now the Admin's, so its signer check reads `admin`, not `owner` |
| D84 | **`minSetback` is not overridden.** It inherits OpenZeppelin's `5 days` | It has no canon basis, and the configured value was identical to the default. An earlier draft also documented it as the bound on an Owner cutting the Curator's delay, which was **false**: `minSetback()` is read only by `_setGrantDelay` and `_setTargetAdminDelay`, and an execution-delay update passes a setback of 0 (`_grantRole`: `withUpdate(executionDelay, 0)`). Its real job is narrow — bounding how fast the Admin can change a grant delay — and OpenZeppelin's default does that job. Dropping the override removes a config key, an override, an immutable, two compiled constants and an error |
| D85 | **`Delays` shrinks to `{curator, grant}`.** The Guardian, Allocator, Owner and Admin carry no execution delay. `grant` applies to all five role ids | User ruling, 2026-09-16: those roles are not timelocked, so a delay field for them had no correct value. A Guardian delay in particular had only harmful values — it would postpone the emergency stop. `grant` is kept and widened to the Admin and Owner roles because an appointment to either is the fastest takeover path. `_setGrantDelay` refuses only `PUBLIC_ROLE`, so the Admin role is allowed |
| D86 | **The Admin's levers are not sealed** | User ruling, 2026-09-16. Consequence, stated because an earlier draft claimed the opposite: **nothing in the role table is write-once.** The binders refuse a second run, but the Admin can still remap any selector with `setTargetFunctionRole`, close any target, or unwire the Guardian's veto, and instantly, because every target admin delay is 0. The Guardian cannot cancel any of it (see Caveats) |
| D87 | **The veneer shrinks to `isCurator`** | User ruling, 2026-09-16. `isOwner`, `isAllocator` and `isGuardian` had no production consumer; off-chain readers call `hasRole`. `isCurator` has two, both in `MetaVifi`: the defend gate and the governance arm of `terminate` |
| D88 | **`deployHubToHeadroom` carries canon's `onlyAllocatorWithinCapOrCurator`, literally**, and the Curator is not granted `ALLOCATOR_ROLE` | User ruling, 2026-09-17, after Umar's review on #172. Canon: "Allocator within the per-defend-window cap, Curator above it" (vificore-tech-spec sections 2.3 and 3.7.4); a Curator escalation "does not consume this budget" (section 3.7.4); and the escalation is not in the timelocked set, which is "registration, admission, cap step" (section 9.4). `AccessManager` maps one selector to one role, so this one function gets a purpose-built gate: **Curator first** — `isCurator(msg.sender)` passes uncapped and uncharged; otherwise the caller must hold the Allocator role and is charged against the cap. Consequences: a principal holding both roles takes the Curator path; the escalation is never timelocked, because `isCurator` ignores execution delay and a Curator cannot `schedule` an Allocator-mapped selector; a scheduled call always arrives from `VifiGovernance` and so always takes the capped Allocator path. **This row replaces two earlier states.** The first forced every Curator to hold `ALLOCATOR_ROLE`, which opened all six Allocator doors to it, and also silently capped the escalation whenever the Curator carried a delay, since the grant inherited that delay. The second recorded that forced grant as a caveat, misreading the ruling: the intent was that nothing *prevents* one principal holding both roles, never that the system *forces* it. The alternative weighed and declined was splitting the door into an Allocator selector and a Curator selector, which fits `AccessManager` natively but would have timelocked the escalation alongside admissions |
| D82 | **Nothing keyed by currency goes in the `Currency` struct unless a swap path reads it** | `MetaVifi.currency(id)` returns `Currency memory`, and `ViFiRouter.swapRForF` / `swapFForRExactOut` each copy that struct — and `expansion` and `contraction` call *into* the router, so the copy is inside the measured path, twice per user operation. The first cut of M11 put `pausedUntil`, `cosignedAt`, `defendSpent` and `defendWindowStart` in the struct and paid ~2,200 gas per field on every swap: +11,565 (+4.27%) on `expansion`, of which only the pause read was the feature. Moving all four to their own mappings recovered 6,744 gas for 91 bytes of extra getter. Bisection pinned the mechanism exactly — the role-gate commit, which adds no field, costs +320. The struct is a payload the router copies, not a namespace for everything keyed by currency |

## Canon conflicts, and which ruling this milestone follows

Canon disagrees with itself on six governance points. Each is resolved by recency (D80), not by
document precedence. Recorded here because the PR implements one side of each.

| Conflict | Sides | Latest ruling | Built |
|---|---|---|---|
| Curator defend cap | architecture-map D-G + overview-tech-spec section 9.1 (25% binds all governance defend spend) vs vificore-tech-spec sections 3.7.4 and 9.8 (Allocator budget only) | #98 batch, 2026-08-24 | Allocator-only. **0xumarkhatab's A2 objection on #111 (2026-09-01) argues this breaks D-J and "needs to be decided rather than assumed" — it is a review comment, not a ruling, so it is flagged, not implemented** |
| Curator parameter changes vetoable | architecture-map D-I (vetoable during timelock) vs vificore-tech-spec section 9.2 (`setCurrencyParams`, no timelock) | OQ-20 2026-07-21 + #149 2026-08-25 | Instant and clamped; revoke covers admissions only |
| θ exit-depth door | core-maths section 5.7, exit clause 3 (Curator-executed, Guardian co-signed, window from forecast) vs vificore-tech-spec section 7.3 (permissionless `foreclose`, window from measured breach) | R4, 2026-07-28 | Permissionless. `core-maths` was never updated; that staleness is reported, not corrected here |
| γ cap | G-48 5% vs `ViFiFactory.MAX_GAMMA = 1e18` | G-48, 2026-07-04 | 5% (D78) |
| Pause class vs signature | vificore-tech-spec section 7.4 (Rnt [0,7d], implying a runtime duration) vs section 9.4 (`pause(bool,bytes32)`, no duration) | OQ-4 table, 2026-08-22 — later than the 07-30 signature ruling | Runtime duration argument |
| Buffer-floor setter | architecture-map OQ-4 (Curator sets, rate-limited, Guardian-vetoable) vs neither component spec printing a setter | docs#139, still open | Out of scope — no vault on main to hold it |

## The split

```
  Admin  (ADMIN_ROLE) ── structure: remap, close, role admins, grant delays
    │ appoints
    ├──▶ Owner ── appoints ──▶ Curator, Allocator
    └──▶ Guardian ── cancel() on Curator and Allocator schedules; pause; co-sign

  VifiGovernance (is AccessManager)            MetaVifi
    roles, delays, schedule/execute/cancel ──▶   i_governance (immutable)
    expiration()                                 pausedUntilOf  (local, hot path)
                                                 defendSpentOf  (state-relative cap)
```

**`VifiGovernance`** holds every role, every delay, and the queue. Its roles are the Admin
(`ADMIN_ROLE`), the Owner, the Curator, the Allocator and the Guardian; Keeper is the absence of
a gate, not a role. The appointment tree is D83. `expiration()` is overridden to return a
constructor immutable (D73); `minSetback()` is inherited unchanged (D84). The Guardian is wired
as AccessManager's *role guardian* for the Curator and Allocator roles, which makes canon's veto
literally `cancel()`.

**`MetaVifi`** holds one immutable `i_governance`, one internal `_requireCanCall(msg.sig)`, the
pause timestamps, the co-sign record and the defend accumulator. The ten `onlyDeployer` sites
become that one check.

**`TerminationLib`** is unchanged by this milestone. Its header draws the boundary the co-sign
must respect: guards stay with their door, the library holds only the effect the doors share.
So the co-sign guard sits in `MetaVifi.terminate` beside the collateral guard, and the library
keeps one terminal effect that neither door rewrites. Housing the guard in the library would
also put a DELEGATECALL on every `terminate`, including the permissionless collateral door.

## Role-to-selector mapping

| Function | Today | Role | `whenNotPaused` |
|---|---|---|---|
| `setFloatStrategy`, `setFactory`, `setRouter` | `onlyDeployer` | Admin, one-shot clause kept (D83) | n/a |
| `listAdapter(address, AdmissionParams)` | registry admission | Curator, delayed (vificore-tech-spec section 7.4) | n/a |
| `delistAdapter(address)` | registry removal of an unwound venue | Curator, delayed | n/a |
| `pushToHub`, `pullFromHub`, `addDepth`, `removeDepth`, `deployIdle` | `onlyDeployer` | Allocator | yes |
| `deployHubToHeadroom` | `onlyDeployer` | Allocator within cap, Curator above | yes |
| `registerCurrency` / `ViFiFactory.createCurrency` | `onlyFactory` / `onlyDeployer` | Curator, delayed | yes |
| `expansion`, `contraction` | `onlyRouter` | unchanged | yes |
| `putFloat`, `drawFloat` | `onlyFloatStrategy` | unchanged | yes — G-49 puts exits inside the pause |
| `pause`, `isPaused` | — | Guardian (new) | n/a |
| `cosignTermination` | — | Guardian (new) | n/a |
| `declareTermination`, the governance door (was the `terminate` governance arm) | — | Curator + recorded co-sign, through `VifiKeeper` | n/a |
| `enforceTermination`, the θ rule door | — | permissionless, through `VifiKeeper` | yes |
| `_forceTermination`, the collateral door, internal to `realizeForLoss` (was the `terminate` collateral arm) | permissionless | unchanged | exempt |
| `realizeForLoss`, `markYield`, `convertExcessHeadroom` | permissionless | unchanged | exempt |

The exemptions follow canon: the marks and the mandatory collateral door keep running during a
pause, or a pause would block the wind-down it exists to permit.

**`deployHubToHeadroom` is the one non-uniform gate (D88).** `AccessManager` maps one selector
to one role id, but canon wants Allocator-within-cap *or* Curator-above-it. So this door alone
carries a purpose-built modifier, `onlyAllocatorWithinCapOrCurator`: a Curator passes uncapped and
uncharged; otherwise the caller must hold the Allocator role and is charged against the cap. The
selector stays mapped to the Allocator role. The Curator holds no Allocator membership, so it
cannot reach the other five Allocator doors. The cap is state-relative (a share of `E_U`), which
no external authority can evaluate, so it stays in-core.

## Pause

```solidity
function pause(bool isGlobal, bytes32 ccy, uint256 duration) external;  // Guardian
function isPaused() external view returns (bool);
function isPaused(bytes32 ccy) external view returns (bool);
```

Two `pausedUntil` timestamps, one singleton-level and one per-VFE. Expiry is computed at read
time, so no keeper is needed to lift a pause. A `duration` above the configured `pause_max` is
**refused, not clamped** — a clamp would tell the Guardian it stopped the protocol for longer
than it did. `pause_max` itself sits inside a compiled 7-day ceiling (G-49).

**No separate unpause function.** Canon's range is `[0, 7d]`, and the zero end gives early
release for free: `pause(…, 0)` writes `pausedUntil = block.timestamp`. One function, both
directions, inside canon's stated range rather than a surface canon never printed.

**Naming hazard:** `MetaVifi:2275` already uses "PAUSE" for I2's funding-rule clamp, canon's
s4. It is unrelated to the Guardian pause and the NatSpec must say so at both sites.

## Config

Every value below is operator-set inside a compiled range it can only tighten (D77).

```toml
[governance]
admin     = "0x..."   # ADMIN_ROLE: structure. Expected to be a timelock or multisig (not enforced)
owner     = "0x..."   # appoints the Curator and Allocator. Same expectation
curator   = "0x..."
allocator = "0x..."
guardian  = "0x..."   # pause + veto (AccessManager role guardian); administered by the Admin

[governance.delays]        # seconds
curator = 0                # admission timelock AND the Guardian veto window (D72)
grant   = 0                # before any new appointment takes effect, all five roles (D85)

[governance.windows]
admission_execution = 86400    # expiration(); compiled max 7d
pause_max           = 604800   # compiled ceiling 7d (G-49)
defend_window       = 86400    # the Allocator's defend-budget period; compiled floor 1d

[governance.caps]
defend_cap_bps = 2_500     # Allocator defend per window, share of E_U; compiled ceiling 2_500

[fees]
max_gamma = "50000000000000000"   # 5% WAD (D78); compiled ceiling 5e16
```

The `[oracle] max_age` line that stood here is gone: D104 in `DESIGN.md` moved `O_R` to the zk
oracle.

`gamma` is WAD because it is a rate, not an amount — `MetaVifi:309`: "THE FEE SHARE IS IN BPS
WHILE THE FEE RATE `gamma` IS IN WAD, on purpose rather than by accident."

### `[governance.todo]` — settings governance will own once their subsystem lands

Listed in config so it is the single index of what governance controls.

```
# tau_o, tau_m, tau_stale per currency   -> #40 (OracleGate), #115
# guarantor_tau                          -> #44, #47
# deploy_epoch_cap                       -> #51
# funding_n                              -> #82
# admission_ramp / exposure_cap          -> #113
# tau_rng, tau_res (Def 9b)              -> no protocol issue
# buffer_floor                           -> no protocol issue (docs#139)
# kappa, delta, reallocation_rate_limit  -> no protocol issue (docs#111 §4.3)
# vault cooldown, epoch length           -> no vault on main; #122/#127 closed
```

## What this does NOT deliver

Stated because the rented shape is only half-real until the role addresses are contracts rather
than keys.

**The delay is rented but not yet installed.** `AccessManager` enforces an execution delay on a
role *it* knows about. Point the Curator role at an EOA with a `curator` delay of 0 and there is
no delay at all. The delay becomes real in one of two ways: a non-zero `curator` delay in
`[governance.delays]`, which makes the Curator schedule then execute; or the Curator address
becoming a Safe behind a **Zodiac Delay modifier**, which enforces cooldown and expiry on the
Safe's own transactions before they ever reach us.

Zodiac's `Delay.sol` carries both `txCooldown` and `txExpiration`, which reproduce canon's
`validAt` and its 1-day execution window on the *caller* side. That matters because it is the
only shape in which a compromised key cannot shorten the Curator's delay. `AccessManager`'s own
delay is set on the grant, and the Owner chooses it: the Owner can revoke the Curator and
re-grant the same address with any execution delay, waiting only the grant delay. An earlier
draft of this paragraph said that cut was "bounded by `minSetback`". It is not — see D84. A Delay
modifier owned by a *separate* Safe cannot be shortened by the Curator or the Owner at all.

Until the Safes and the Delay modifier are deployed and the addresses in `[governance]` point at
them, this milestone delivers the *enforcement surface* — the gates, the cap clamps, the pause,
the co-sign — with the delays set to whatever the config says, which for a testnet is zero. That
is feature-complete against canon's modifier surface and **not** feature-parity with canon's
threat model. The follow-up that closes it is deploy wiring, not Solidity.

Also out of scope, each for want of a subsystem on main rather than a decision: the θ door's
grace-window tolling (no `foreclose`; the θ door now exists as `enforceTermination`), the admission cap ramp (#113), and everything in
`[governance.todo]`. Issue #195 supplies the registry admission flow.

## Caveats

Hazards this milestone accepts rather than closes. Each would need purpose-built code to fix, and
the ruling (2026-09-16) is that such fixes are recorded, not built. Every one is verified against
`AccessManager.sol` at OpenZeppelin v5.6.1.

1. **The Admin and Owner are expected to be timelock or multisig contracts, and nothing enforces
   it.** Neither role carries an execution delay (D85), so an EOA holder acts instantly. Nor can
   anyone cancel what they do: `cancel` authorises the scheduler, an admin, or the guardian of the
   *function's* role, and the manager's own functions resolve to `ADMIN_ROLE`. The Guardian cannot
   cancel any Admin or Owner operation. `config.toml` currently appoints one EOA to every role.
2. **The Curator's timelock is capped by the grant delay.** The Owner can revoke the Curator and
   re-grant the same address with any execution delay it picks, waiting only `grant`. So against a
   compromised Owner the effective admission timelock is the smaller of `curator` and `grant`.
   `grant` should be at least `curator`. Nothing on-chain enforces it. A test asserts the committed
   `config.toml` satisfies it, so this repo's own config cannot drift below it, but a deployment
   built from any other file can.
3. **Revocation is instant; appointment is not.** `_revokeRole` deletes membership with no delay,
   while a new holder waits `grant`. Placing the Guardian under the Admin (D83) keeps an Owner
   compromise from removing the pause and veto, but an Admin compromise can still do it at once —
   and the grant delay then lengthens the window before a replacement Guardian exists.
4. **Every grant delay reads as zero for the first five days after deployment.** The constructor's
   own `_setGrantDelay` goes through `Time.withUpdate`, which applies `minSetback` even to the
   first change off zero. Inherent to OpenZeppelin; appointments in that window are instant
   whatever `config.toml` says.
5. **Nothing in the role table is write-once (D86).** The Admin can remap any selector, close any
   target or unwire the Guardian's veto instantly. OpenZeppelin's own way to slow that down,
   without sealing, is a non-zero `setTargetAdminDelay` on `MetaVifi` and `ViFiFactory`; that
   would buy time and visibility but still no veto.
6. **The Curator's defend escalation is uncapped and instant (D88).** That is canon's reading —
   the escalation sits above the cap and outside the timelocked set — but it means a compromised
   Curator key can move a currency's whole hub into headroom in one call, with no delay the
   Guardian could cancel. Umar's A2 objection on docs#111, that an unbounded Curator breaks D-J,
   is about exactly this and remains open.
7. **Resolved (2026-09-29): the deploy no longer assumes one holder for several roles.** Any key
   runs genesis: `VifiGovernance` seats it in every role, genesis wires the one-time pointers
   (the oracle gate's Curator bindings among them; no AYC venue is listed at genesis, issue #195),
   and its last calls sweep every role to `[governance.<chainId>]`, five Safes. Currency admission
   and AYC venue listing are each a Curator Safe batch, immediate or delayed:
   `ProposeCurrencyAdmission` and `ProposeListAdapter` both call `Deploy.curatorDelay`, simulate
   the batch as the Curator, and write either one direct batch or a `schedule` and an `execute`
   batch for the same Safe. Neither script calls a Curator door directly with no delay option.
8. **A termination co-sign cannot be withdrawn, and the pause is no brake on it.** User ruling,
   2026-09-17. Nothing clears `cosignedAtOf[id]`, and with no expiry (D76) a co-sign is a
   standing consent until the currency terminates. It outlives the situation that prompted it,
   and it passes to whoever holds the roles later: a newly appointed or compromised Curator can
   spend it, and a new Guardian cannot retract its predecessor's consent. A co-sign on the wrong
   currency cannot be undone. **Nor can the Guardian stop it by pausing**: `terminate` carries no
   pause gate, which matches canon — vificore-tech-spec section 7.3 declares the governance door without one,
   and only the θ rule door is pause-gated (the same section). Measured, not inferred: co-sign, pause
   (per-VFE or global), then the Curator's `terminate` succeeds. An earlier revision of the
   `cosignTermination` NatSpec claimed the pause was the Guardian's answer; that was false. The
   only stop is the Owner revoking the Curator, and the successor inherits the same co-sign.
   The rejected alternative, a Guardian-callable withdrawal, is filed on docs#111 beside expiry.
