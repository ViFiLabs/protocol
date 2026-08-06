# Plan: issue #28 - `poke` primitive with hold-last and staleness degradation

Rebuilt against `origin/main` at `8015634` (merge of #99, contraction primitive).
The earlier plan is superseded: it ruled that #28 stacks on #88, and #88 is now
in main.

## Status of the inputs

| Input | State | Consequence for this ticket |
|---|---|---|
| [#28](https://github.com/ViFiLabs/protocol/issues/28) | open | The task list below is unchanged. |
| OracleGate tech spec ([docs #112](https://github.com/ViFiLabs/protocol_design_docs/pull/112)) | **open, not merged**, "draft in progress" | Topology is ratified. The ABI is marked "proposals, not ratified" (OQ-2a). |
| vificore tech spec | **not on docs main** | The whole `tech-spec/` tree lives on `feat/add-oraclegate-tech-spec` and `feat/add-overview-tech-spec`. Verified at docs `3eebade`. |
| `feat/oracle-poke-issue-28` (`8394689`) | stale base, sound content | Its base is the pre-merge router branch, which is not an ancestor of main. Its `RegistrationConfig` change is correct: see R4. |

`tech-spec/` has never been merged to docs main, so every
`blob/main/tech-spec/...` backlink (in this repo's NatSpec, and in issue #28
itself) resolves to a 404 today. That does not block this ticket, but do not
"fix" a link by pointing it somewhere else: the target is correct and the
branch is what is missing.

The spec is unmerged, so this ticket must depend only on the parts the spec
marks ratified: the three-contract topology, the state-ownership table
(section 5.5), and the degrade state machine (section 4). The gate ABI is a
proposal. #40 owns the gate and can still change it.

## Scope

From the issue:

1. `poke` updates the stored rate only through the gate's accept path. A
   rejection holds the last rate.
2. Staleness turns the `lambda = 1` degradation on. A fresh accepted print
   clears it.
3. The state diff is repricing fields only. No bucket moves. The entry is
   permissionless and exits through the close-assert.

## What main already provides

- `VFE.oR` (offset 14) and `VFE.oRTimestamp` (offset 15) exist. Only test
  harnesses write them. There is no production writer.
- `RegistrationConfig.gateConfig` holds `b`, `m`, `tauO`, `tauStale`.
- `Poked(bytes32 indexed ccy, uint256 newRate)` is already declared on
  `IViFiCore`. Its dev block already names `poke` and spec 3.7.1. **No event
  surface work is needed**, and the `lint-events` gate stays at 23 declarations.
- The `selfLock` modifier exists. Its NatSpec already lists `poke` as a future
  direct entry.
- `VARQ._issuance` computes `lambda = FR = P_R / O_R`. It has no staleness
  branch.
- `VARQ.contraction` prices off the internal `P_R = S_F / S_R`. It never reads
  `vfe.oR`.

## Rulings

### R1 - Branch base: fresh branch off `main`

Start `feat/oracle-poke` from `main`. Do not build on
`feat/oracle-poke-issue-28`.

That branch descends from the router branch as it stood before #88 merged.
Shottah rebased and merged that history, so the branch's base commits are not
ancestors of main. Treat `8394689` as a reference diff, not as a base. Its
shape is close to correct and the rulings below say which parts to keep.

### R2 - Gate ABI: adopt the spec's proposal verbatim

```solidity
enum RejectReason { NONE, NO_PRINT, ALREADY_ACCEPTED, STALE_PUBLICATION, DEVIATION, MOVE_BUDGET, READ_FAILURE }

function poke() external returns (bool accepted, uint256 newRate, RejectReason reason);
```

The spec marks this unratified, but it is the only published shape, and #40
owns any change. Copy it exactly so a later spec merge is a no-op or a clean
rename.

OQ-2a lists this ABI as **blocking, "before gate code"**. #28 writes only the
interface and a permissive stub, which the issue already scopes in, so the
exposure is one interface file and one mock. Do not let the stub grow logic:
everything the guard does is #40's, and #40 is what OQ-2a actually blocks.

### R3 - `poke` does NOT call `_touch`

`poke` takes `selfLock`, so `_lock()` still runs the close-assert. It does not
register the currency in the touched set.

The reason is that the standing identities cannot detect this operation.
I1 through I5 and I9 are functions of `sU`, `sR`, `sF`, `xR`, `yF`, `wF`,
`wTknF`, `zF`, `zR` and `eU`. None of them read `oR` or `oRTimestamp`. So
`check(ccy)` after a poke is a guaranteed no-op that costs about 55k gas on
the keeper hot path.

The all-zero P3 row is still proven, and proven more strongly: the issue asks
for a harness state-diff test that asserts **every** field is unchanged except
the two repricing fields. That is stricter than the six identities `check`
evaluates. The delta close-assert in `_lock()` still runs, so `poke` also
cannot leave an open delta.

### R4 - The gate address goes at `RegistrationConfig` position 2

Insert `address oracleGate` between `iR` and `gateConfig`. Bump
`CoreSlots.REGISTRATION_FIAT_PROXY_OFFSET` from 5 to 6.

`poke` needs a per-currency gate address and main has no field for one. The
placement is not a free choice: vificore spec 2.3 prints the struct with
`oracleGate` at position 2, above `gateConfig`, and describes it as
"registration-fixed, like fiatProxy". Follow the printed order.

| Struct | Field | main | after |
|---|---|---|---|
| `RegistrationConfig` | `oracleGate` | absent | 2 (new) |
| `RegistrationConfig` | `gateConfig` | 2-4 | 3-5 |
| `RegistrationConfig` | `fiatProxy` | 5 | **6** |
| `VFE` | `config` | 17 | 17 (unchanged) |
| `VFE` | `fiatProxy` (derived) | 22 | **23** |
| `VFE` | `status` | 25 | 26 |
| `VFE` | `lockedRate` | 26 | 27 |
| `VFE` | `thetaBreachedAt` | 27 | 28 |

**This moves the one composite offset `CoreSlots` derives**, so it is a
published-layout change, not an append. `DeltaResolver` reads
`CoreSlots.fiatProxySlot(key)` through `extsload`, so the constant and the
struct must move together or the router reads the wrong slot. Update
`CoreSlots` (the constant and its doc table), `test_layout_snapshotFreeze()`,
and the `CoreSlots` slot tests in the same commit.

Note the tension to expect in review. OracleGate spec section 2.1 states
"No field is removed and no offset moves; `fiatProxy` stays put." That
sentence is about **not deleting `gateConfig`** when the live guard params move
to the gate. It is written against the spec's own printed struct, which already
carries `oracleGate`. It does not hold against main, which never had the field.
Adding it necessarily moves `fiatProxy`. Say this in the PR body so a reviewer
who reads only the OracleGate spec does not read the offset move as a mistake.

Codex already made exactly this change on the stale branch (`oracleGate` at
position 2, `REGISTRATION_FIAT_PROXY_OFFSET` 5 to 6). Keep it verbatim.

No production writer exists yet. `registerCurrency` is #36. Seed the field from
the test harness, exactly as `oR` is seeded today.

### R5 - Call the gate with a low-level `call`, not `try`/`catch`

The spec requires the Core to classify a failed gate read as `READ_FAILURE` and
continue. It must not bubble the revert.

`try`/`catch` does not cover the failure that matters. A misconfigured gate
address that points at an EOA returns success with zero-length returndata.
`try` takes the success path, then fails to decode outside the `catch` block,
and the whole call reverts. A low-level `call` plus an explicit
`returndata.length` check classifies that case correctly.

So: `call` the selector, require success, require `returndata.length == 96`,
then `abi.decode`. Any other outcome is `READ_FAILURE` and holds last.

Keep Codex's low-level call and manual decode. Drop `OracleCallGuard`: `take`
already makes an untrusted external call with the lock open, guarded only by
the checkpoint, and `ReentrantToken` covers that path.

### R6 - Do NOT factor `_poke` for the OQ-4 self-heal

Implement the gate call inline in the external `poke`.

The OQ-4 self-heal (spec section 5.4) is its own ticket, blocked by #28 and
#30. In this ticket the degradation is a single clamp line in `_issuance`. The
self-heal ticket replaces that line with the branching form and extracts the
shared helper at that point. An unused internal seam now is scaffolding ahead
of its requirement.

Record two reasons the split will be needed, because neither is obvious:

1. `_unlock()` reverts `VFC__AlreadyUnlocked` when the lock is open, so the
   self-heal fires inside an open session and can never call a `selfLock`
   entry.
2. Spec section 5.4's pseudocode writes `oR` and `oRTimestamp` from the pricing
   path. `_issuance` is `private view` today, so the self-heal ticket must drop
   `view` from it and from every caller that inherits the mutability. Keep
   `_issuance` `view` in this ticket: the clamp only reads.

### R7 - `tauStale` stays inside `OracleGateConfig`

Leave the field where it is.

Spec section 5.5 requires the Core to own `tauStale` so the staleness check is
a local `SLOAD` and not an external call. `VFE.config.gateConfig.tauStale` is
Core storage, so that requirement already holds. The check reads two slots
rather than one, which does not affect the design basis.

The modeling wart is real: `gateConfig` is described as the genesis seed handed
to the gate, and the gate never reads `tauStale`. Note the exception in the
struct's NatSpec. Moving it is offset-neutral but buys only tidiness, and
parameter homes are due to move wholesale with #39 and #40.

## Implementation

### `src/interfaces/IOracleGate.sol` (new)

`RejectReason` and `poke()` per R2. Document that only the Core calls it and
that it never reverts on a rejected print.

### `src/utils/DataTypes.sol`

Append `address oracleGate` to `RegistrationConfig` per R4. Add the `tauStale`
exception note per R7.

### `src/ViFiCore.sol`

```solidity
/// @inheritdoc IViFiCore
/// @dev Keeper entry, permissionless (spec 9.5), through the direct door
///      (spec 5.1). Routes to the currency's gate: on accept it stores O_R and
///      stamps the acceptance time, on reject it holds the last rate. The P3
///      row is all-zero, so only the two repricing fields move and the
///      currency is deliberately not touched (the standing identities do not
///      read them). A gate that reverts or answers off-ABI is a read failure,
///      not a revert: the rate holds and staleness decides pricing.
function poke(bytes32 ccy) external selfLock {
    _requireVFiat(ccy);
    // gate call per R5; on accept write oR + oRTimestamp and emit Poked
}
```

Declare `poke` on `IViFiCore` beside the existing `Poked` event.

### `src/libraries/VARQ.sol`

One line in `_issuance`, after the `sR == 0` early return:

```solidity
// Past tau_stale with no accepted print the currency prices unsubsidized
// (OracleGate spec section 4). The rate is kept; only lambda is clamped.
if (block.timestamp > uint256(vfe.oRTimestamp) + uint256(vfe.config.gateConfig.tauStale)) {
    return dU;
}
```

`contraction` needs no change. It prices off `P_R = S_F / S_R` and never reads
`vfe.oR`, so the degradation is expansion-only. State that in the PR body,
because a reviewer will reasonably ask.

### `src/utils/Errors.sol`

Only what `poke` itself can raise. Rejection and read failure are not errors.

### `src/mocks/OracleGate.sol`

A permissive stub behind the real interface, per the issue's out-of-scope note.
`src/mocks/` is a documented row in AGENTS.md, excluded from coverage and from
the event gate.

## Testing

`test/ViFiCorePoke.t.sol`, plus a gate stub in `test/utils/`.

- **Unit**: accept writes both fields and emits `Poked`; reject holds the last
  rate and emits nothing; a reverting gate holds last; a gate returning short
  returndata holds last.
- **Unit**: staleness degrades expansion to `lambda = 1`, and one accepted
  print restores the normal funding rule.
- **State diff (the issue's invariant)**: a harness snapshots every VFE field
  before and after a poke, and asserts only `oR` and `oRTimestamp` moved. This
  is what proves the all-zero P3 row under R3.
- **Unit**: `poke` reverts when the lock is already open, which pins the
  direct-door regime and is the mechanism R6 records.
- **Fuzz**: arbitrary accept/reject/silence sequences against the hold-last and
  staleness state machine. Assert the rate is monotone in acceptances, and that
  Fresh and Stale follow only from the acceptance clock.

Codex's fuzz test `test_fuzz_poke_holdLastAndAcceptanceTimeMonotonic` failed on
the stale branch. The trace showed the implementation was right and the test
expectation was wrong. Re-derive the expectation when the test is ported.

Drop the test that only exercises the mock. It asserts the stub, not the Core.

## Out of scope

- The gate's validity logic (`b`, `tauO`, `m`, `tauM`): #40.
- OQ-8, the Guardian pause against the stale clock. The max pause is 7d and the
  default `tauStale` is 72h, so a full-length pause mechanically forces a
  degrade on unpause. Whether `poke` is pause-exempt, or the clock suspends,
  is unspecified. The pause itself is #39, so nothing here can resolve it. Do
  not invent an exemption in this ticket.
- The OQ-4 self-heal on the operation path: its own ticket, blocked by #28 and
  #30.
- `registerCurrency` writing `oracleGate` and the genesis `oRTimestamp`: #36.
- `OracleZk` and the relayer: off-chain and #40's upstream.
- Keeper bundling: the ViFiKeeper ticket.

## Verification

```bash
forge build --sizes
FOUNDRY_PROFILE=pr FORGE_SNAPSHOT_CHECK=true forge test --isolate
python tooling/check_event_surface.py   # must stay at 23 declarations
forge fmt --check                       # repo-wide CRLF noise is pre-existing
```

The layout freeze snapshot changes by design under R4. Re-record it and commit
the diff as the review artifact.

Commit scopes: `oracle` and `core` are both in the enforced list in
`.pre-commit-config.yaml`. Use `feat(oracle)` for the gate seam and the
degradation, matching the issue title, and `feat(core)` for the storage and
`ViFiCore` entry.
