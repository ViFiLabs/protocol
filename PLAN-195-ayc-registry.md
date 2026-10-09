# Issue 195: AYC venue registry

Base: PR #256, commit `6fc423d1069ab6e06da87be5b2d574de31426148`.
Issue: https://github.com/ViFiLabs/protocol/issues/195

## Scope and rules

The core admits several synchronous USDC adapters. Each venue has a fixed admission row,
a remaining principal basis, and its own recognition watermark. Deposits select a venue.
Payments use idle USDC first, then venues in listing order.

Authority:

- [Core specification 2.4](https://github.com/ViFiLabs/protocol_design_docs/blob/main/tech-spec/vificore-tech-spec.md#24-aave-per-asset-risk-stewardship-in-a-shared-pool)
- [Signed mark, core maths 5.5](https://github.com/ViFiLabs/protocol_design_docs/blob/main/research/mathdocs/core-maths.md#55-yield-mark-ayc-accrual-d-b)
- `DESIGN-custody.md`, D33 and D52.

Keep PR #256's fixes: withdrawals reduce basis in proportion to capped value; consumed
value reduces a watermark with a zero floor. Donations cannot renew a gain allowance.

## Implementation sequence

1. Add `DataTypes.AdmissionParams` and the append-only registry state. Put admission,
   deposits, valuation snapshots, and ordered funding in an external `AycLib`.
2. Add the documented registry and adapter interfaces. Define new errors in `Errors.sol`
   and events on `IMetaVifi`. Preserve old selectors and the singleton storage slot as
   deprecated entries. They must not select an implicit default venue.
3. Add `listAdapter`, with the delayed Curator gate. Refuse zero, duplicate, code-free,
   foreign-core, foreign-USDC, and asynchronous adapters. Limit the gain ceiling to
   10,000 bps, the existing deployment bound. Zero remains a valid gain ceiling and cap.
4. Remove the gain argument from adapter constructors. Read the ceiling from the core's
   admission row. Add OZ transient reentrancy guards. Preserve the proportional basis
   calculation. Check exact token delivery and compute consumed value inside the guarded
   withdrawal: a failed post-withdrawal valuation must roll back that venue's withdrawal
   so the ordered funding loop can continue safely.
5. Add `deployIdle(venue, amount)`. Check the cap against principal, before moving USDC.
   Reconcile the watermark and charge actual deposit friction to the float. Keep any
   new unbooked gain outside the principal booking.
6. Take a per-venue valuation snapshot for each mark. A failed read holds that venue at
   its watermark and reports it as unreadable. Use total backing for the loss ladder.
   Bound each loss booking by that venue's own loss. Recognize gains only from remaining
   total slack, so backing used to absorb a loss cannot also be booked as yield.
7. Change all funding and impairment paths to use the registry. Funding visits venues in
   listing order, skips failed reads or withdrawals, and updates each successful venue's
   watermark. If the full payment cannot be made, revert the whole payment.
8. Update governance selectors, deploy helpers, enrollment, configuration, and current
   runbook notes. Enrollment runs once per venue and supports the governance delay.
9. Update existing fixtures and add the tests below. Record the affected gas and size
   snapshots with Foundry v1.8.1, the `pr` profile, and `--isolate`.

## Removal decision

This plan has no delist entry point. A listed venue remains in the enumeration even when its
cap and position are zero. This preserves its watermark and the payment order. Removal of a
fully unwound venue is `delistAdapter` (#263). Cap changes and their ramp belong to #113.

## Verification

- Exact custom errors for each listing refusal; a real delayed Curator schedule, early
  refusal, execution, expiry, and Guardian cancellation.
- Cap equality, one raw USDC unit over the cap, repeated deposits, and a zero-cap venue.
  Donations and valuation changes must not change the principal cap check.
- Adapter reentry through a malicious token or venue; failed calls restore basis and funds.
- Gains and losses in separate venues, in both listing orders; full and partial stage-1
  absorption; repeated marks; no duplicate yield recognition; independent watermarks.
- Several losing venues, to prove one venue cannot absorb another venue's watermark debit.
- Reverting valuation reads and failed withdrawals before a healthy paying venue; test
  marking, contraction, and termination, plus recovery after the read succeeds again.
- A pinned Base fork with both Sky (`SusdsAdapter`) and Morpho (`ERC4626Adapter`). Sum all
  venue values in the backing assertion. Keep PR #256's donation and withdrawal fuzz tests.
- Contraction gas with one and several venues. Runtime size assertions for `MetaVifi`,
  `MetaVifiHarness`, and the new library; each must stay within 24,576 bytes.
- `forge fmt --check`, the event check, production size build, affected suites, then the
  PR-profile suite with snapshot checking. Coverage must meet the repository gate.

## Outside this change

Cap ramps (#113), lasting staleness and circuit-breaker policy (#115), haircuts, publisher
trust bands, harvest cadence, asset rebalancing, settlement divest, and airlock batches.
Listing order is the withdrawal policy until a separate allocation policy replaces it.

## Completion record

Implemented in `AycLib`, `WaterfallLib`, the registry and adapter interfaces, `MetaVifi`,
`BaseAYCAdapter`, governance, and the enrollment helper and script. Existing fixtures use
explicit admission rows and venue addresses. `MultiVenue.t.sol` and `lib/AycLib.t.sol`
cover combined backing, separate marks, cap checks, faults, and ordered payments.

Coverage: 925 tests passed; 99.34% of production lines covered (2,109/2,123), excluding
scripts, tests, and testnet mocks. `AycLib` and `BaseAYCAdapter` have 100% line coverage.
The standard coverage build passes without `--ir-minimum`. Every new registry-library
line and branch is covered. Failed transfers and post-pull reads restore funds and basis.

The PR profile passed all 929 tests with snapshot checking enabled. After the final
name corrections, the build passed and 94 affected and snapshot tests passed again with
snapshot checking enabled. Runtime instructions match the full-run artifacts for AycLib,
MetaVifi, MetaVifiHarness, WaterfallLib, and the adversarial adapter, after metadata and
link addresses are excluded from the comparison.

`forge build --skip 'test/**' --sizes`, `forge fmt --check`, the event-surface check,
and `git diff --check` passed. Foundry v1.8.1 was used. The dependency gitlinks were not
changed; Foundry reports existing differences between those gitlinks and foundry.lock.

Final runtime sizes: MetaVifi 21,535 bytes; MetaVifiHarness 21,624 bytes; AycLib 4,002 bytes.
The core has 3,041 bytes of EIP-170 headroom. The suite asserts all three size limits.

New gas snapshots: listAdapter 155,374; deployIdle into Sky 220,603; contraction through
Morpho 711,897; contraction through Morpho and Sky 820,841. The two contraction cases use
different venue mechanisms, so their difference includes those venue costs. Existing
adapter, router, lens, and core snapshots were updated. Exact receipt and final valuation
checks add withdrawal reads: ERC4626Adapter withdrawal rose from 342,940 to 355,672 gas;
Sky withdrawal rose from 125,145 to 143,060 gas.

The default admission cap is zero. Operators must set a venue's cap before enrollment
can permit deposits. A failed-read watermark can be stale; lasting staleness policy is
still #115. Venues cannot be removed, and admission rows cannot be changed in this issue.
The work is based on open PR #256 and must retain that dependency.

## Minimal diff revision

Keep the valid accounting, adapter, config, and deployment comments. Update the old
single-venue descriptions. Keep the shared AYC setup in `test/Ayc.t.sol` and restore
`CoreLib` exactly to the PR base. This reduces deletions from 1,093 to 579 lines.

The full-suite and coverage figures above precede this revision. All 72 AYC tests passed
in the broader repeat. That repeat was stopped after 834 passes and no failures once
unchanged runtime instructions were confirmed for eight contracts and libraries.
All 23 gas and size snapshot checks then passed with snapshot checking enabled. No
snapshots changed. Build, format, event-surface, and diff checks passed.
