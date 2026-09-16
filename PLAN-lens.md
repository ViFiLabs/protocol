# Lens port plan (handover)

Handover for bringing the read lens (`ViFiLens`) forward from #142's branch onto today's `main`.
Written 2026-09-16 against `main` at `194d881`. Read this top to bottom before touching code.

## What the lens is, and why it is wanted

An unprivileged, replaceable, stateless read layer over the core, the spec's "StateView" pattern
([vificore-tech-spec 3.8.1](https://github.com/ViFiLabs/protocol_design_docs/blob/main/tech-spec/vificore-tech-spec.md)):
it derives a storage slot, reads it through the core's external storage surface, decodes it, and
returns a named getter. It holds no state but the core address, so a redeploy supersedes it with no
core change and consumers pin it by address.

It is wanted for two reasons. `MetaVifi` exposes only part of its own books (`maxDraw`, `cU`,
`navL`, `residualDepth`, the full `currency(id)` struct), while the float, the parked books and the
hub have no getters at all; and the frontend and the tests both want named reads instead of
`currency(id)` field-hopping. Filed as [#143](https://github.com/ViFiLabs/protocol/issues/143) (the
lens and extsload pattern) and [#145](https://github.com/ViFiLabs/protocol/issues/145) (a
pre-broadcast chain guard on the lens deploy script).

## Source material

The old implementation is complete and small, but it decodes the pre-rename architecture. Mine it
for shape, not for code.

| Ref | What it holds | What to take |
|---|---|---|
| `git show origin/feat/deploy-vifi-router-lens:src/ViFiLens.sol` | 55 lines, the lens: one getter per read, slot derivation then `extsload`/`exttload` | the getter list and the shape |
| `git show origin/feat/deploy-vifi-router-lens:src/interfaces/IViFiLens.sol` | 75 lines, the NatSpec surface | the doc style: units, the "live read, never a settlement price" warnings, the off-chain-reader guard |
| `git show origin/feat/deploy-vifi-router-lens:src/ViFiLensStorage.sol` | 19 lines: the immutable core plus a zero check | the storage-base split (AGENTS section 2) |
| `git show origin/feat/deploy-vifi-router-lens:test/ViFiLens.t.sol` | 111 lines | the test shape: decode a live value, assert it against the core's own answer |
| `git show origin/feat/deploy-vifi-router-lens:script/DeployViFiLens.s.sol` | 48 lines: `Deploy.lens(core)` plus post-deploy self-tests that can fire | the deploy-script shape |
| branch `origin/build/issue-145-lens-chain-guard`, commit `8bb1b07` | the lens deploy script's unsupported-chain refusal, written against the old tree | the intent of #145 |
| PR [#142](https://github.com/ViFiLabs/protocol/pull/142) | its Makefile targets, the one-command system deploy and `export_deployment_manifest.py` | the target names and the manifest idea (see Out of scope) |

## What does not transfer

Every dependency of the old lens is gone from `main`. Do not resurrect them.

- `CoreSlots` (ERC-7201 namespace slot derivations), `CurrencyDelta._computeSlot`, `src/utils/Money.sol` (`Dollars`, `Fiat`), `Errors.VFL__ZeroCore`, `IViFiCore.extsload`/`exttload`, and the ERC-6909 balance table all have zero hits on `main`.
- The old `circulatingSupply` reads a first-party `wF` slot that does not exist here, and the old `vFiatBalanceOf` reads a 6909 table that does not exist here: on `main` the vFiat is a real ERC-20 (`src/FT.sol`).
- The old `currencyDelta` reads a first-party transient slot: on `main` the only deltas are v4's own, read through `poolManager.currencyDelta` (`src/ViFiRouter.sol:339`).
- `src/utils/` does not exist; the error and type conventions now live where AGENTS sections 2 and 3 place them.

## Target state

- `src/interfaces/IViFiLens.sol`: the full NatSpec surface, warnings included.
- `src/ViFiLens.sol` plus `src/ViFiLensStorage.sol`: the immutable core binding and the getters, with the section banners and the figlet banner a top-level deployable takes.
- `script/helpers/Deploy.sol`: a `lens(meta)` helper section, and a `bind`-only-if-needed decision recorded (the lens has no core-side binding, so none is expected).
- `script/04_Lens.s.sol` (next free number; the router took `01`): a thin shell, `run(address core_)`, `--sig "run(address)"`, matching `01_Router.s.sol`'s guard shape, plus a `make deploy-lens` and `deploy-lens-simulate` pair. Any new script target joins `FORGE_SCRIPT_TARGETS` in the Makefile, which is what makes the first run after a change work.
- `script/README.md`: a row in the at-a-glance table and a short section, the way step 6 documents the router.
- `test/ViFiLens.t.sol`: the fork suite, and the usual snapshots for a new deployable.

## Getter map

| Old getter | Old source | On `main` |
|---|---|---|
| `float()` | `aU` slot | `aU` has no getter. Read the slot, or expose it and pin the number against `maxDraw()` (the same value) in a test |
| `circulatingSupply(ccy)` | a `wF` slot | no stored `wF`. Derive it from the registry and the FT supply, or drop the getter and say why |
| `supplyBreakdown(ccy)` | `wTknF`, `xSynF`, `yF`, `zF` slots | `yF` and `zF` are in the `currency(id)` struct (`zF` is stored, `yF` is the pool leg); `wTknF` and `xSynF` have no twin here |
| `vFiatBalanceOf(owner, ccy)` | the 6909 table | `IERC20(address(c.ft)).balanceOf(owner)`, a plain read that needs no lens; consider dropping |
| `currencyDelta(target, key)` | a first-party transient slot | v4's `poolManager.currencyDelta(address(this), currency)`, only meaningful inside a lock; consider delegating to it or dropping |
| `version()` | a constant | keep: `"1.0.0"`, and see #63's posture |

Add what the POC actually lacks and wants by name: the per-currency books (`sU`, `hU`, `qU`, `bU`, and their four-term sum), the parked books (`zF`, `zR`), the hub, and the float. Check each against `MetaVifi.currency(id)` and the tests that already assert those values, so the lens is pinned to the same numbers.

## Steps

- [x] Read the source material above and `MetaVifi.sol`'s storage, and decide per getter: port, derive, or drop with a written reason (the map below was decided against the landed core: `aU` is already public and `currency(id)` already returns the whole entry)
- [x] Decide how the lens reads: `extsload` against `MetaVifi`'s layout (document the assumed layout for callers per AGENTS section 14, and pin the slots in a test) or a small set of new public getters on `MetaVifi` (measure the EIP-170 headroom first: 4,806 bytes at the 2026-09-16 deploy) - RULED: the core's own ABI, no `extsload` and no core change; ruling recorded in `IViFiLens.sol`'s header
- [x] Write `IViFiLens` and `ViFiLens` with the old doc style, warnings included
- [x] Add `Deploy.lens` and the `04_Lens` script, and answer #145 on this path: refuse an unsupported chain before the broadcast the way the merged scripts do, or record that the core's own code check covers it (RECORDED, not refused: the lens has no chain-keyed dependency; the core code-length check is the guard)
- [x] Add the Makefile target pair and wire it into `FORGE_SCRIPT_TARGETS`
- [x] Rehearse: `make deploy-lens-simulate CORE=0xAF59A0bAFA24Cb78ECD222E8036536DC0e22313B CHAIN_ID=84532` against the live POC core, then broadcast and commit the `broadcast/` record (simulate green on 84532; the broadcast itself is blocked on the keystore password and waits for the operator)
- [x] Update `script/README.md`
- [x] Close #143 and #145 with comments pointing at the landed lens and its guard (or re-scope what remains) (comments posted; both close on merge)

## Acceptance

- `forge build --sizes`, `forge fmt --check`, the event-surface check, and the Sepolia suite all pass; `src/` coverage stays at or above the gate.
- The lens's every number is asserted against the core's own answer for the same quantity in `test/ViFiLens.t.sol`.
- The deploy rehearses green, broadcasts on 84532 against the live core, and commits its `broadcast/01`-style record.
- No new state lives in the lens beyond the core address, and no getter is documented as anything but a live read.

## Pitfalls

- Do not add getters to `MetaVifi` without checking the 24 KB wall; the lens exists to spend someone else's bytecode on reads.
- The storage-layout assumption is the whole risk of the extsload route: pin it in a test and document it, or the first struct change silently misreads.
- Keep the "live read, not a settlement price" warning on every getter that can move inside a block.
- The POC core is live on Base Sepolia at `0xAF59A0bAFA24Cb78ECD222E8036536DC0e22313B`; the rehearsal and the tests should use it.
- New script targets must join `FORGE_SCRIPT_TARGETS`, or the first run after a source change dies in the target lookup.

## Out of scope

- The frontend ABI and address manifest from #142 (`tooling/export_deployment_manifest.py`, `deployments/<chain>.json`): a real gap, but its own small PR.
- Any new core state or getter surface beyond what a read needs: the governance work (PR #172) and #143's own scope boundary decide that.
- Indexer-facing events: the lens declares none, so the event-surface checker is not a factor.
- The `StablePairHook` spike (#170) and the Keeper bundle (#52).
