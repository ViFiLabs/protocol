# Cyfrin audit remediation

Review baseline `47de00c`.

| Finding | Outcome | Commits | Regression |
|---|---|---|---|
| [Cyfrin #2](https://github.com/Cyfrin/audit-2026-10-vifi/issues/2) / [ViFi #393](https://github.com/ViFiLabs/protocol/issues/393) | Fixed. VARQ expansions and depth additions return to par at the oracle crossing or when the subsidy reaches available headroom. Exact-output sizing uses the same funding curve. | Fix `1638d08`. Follow-up `61f046d`. | [LambdaTest](../../test/Lambda.t.sol) (`test_expansion_stopsAtTheOracleCrossingWhenSubsidized`, `test_expansion_stopsAtTheOracleCrossingWhenThrottled`, `test_expansion_landsAtTheExactHeadroomTie`, and its one-WAD-wei neighbors). |
| [Cyfrin #8](https://github.com/Cyfrin/audit-2026-10-vifi/issues/8) / [ViFi #401](https://github.com/ViFiLabs/protocol/issues/401) | Fixed. The bound ssAMM hook's theta sync rejects swaps after termination. Guarantor exits and claims remain available. | Fix `c652b5c`. Follow-ups `042f916` and `59863f9`. | [`ssAMMLiquidity.t.sol`](../../test/ssAMMLiquidity.t.sol) (`test_swap_refusesTerminatedCurrencyInBothDirectionsAndModes`). |
| [Cyfrin #11](https://github.com/Cyfrin/audit-2026-10-vifi/issues/11) / [ViFi #391](https://github.com/ViFiLabs/protocol/issues/391) | Fixed. `publishRate` refuses a claim whose epoch is not the bound verifier's current epoch, before it stores the print. A verifier with no epoch getter fails closed. The Base verifier reports epoch 1. | `c9798ff` | [`OracleZk.t.sol`](../../test/OracleZk.t.sol) (`test_publishRate_refusesAClaimSignedForARetiredEpoch`, `test_publishRate_refusesAClaimNamingEpochZero`, `test_publishRate_failsClosedOnAVerifierWithoutAnEpoch` and `test_fork_theBaseVerifierReportsItsCurrentEpoch`). |
| [Cyfrin #14](https://github.com/Cyfrin/audit-2026-10-vifi/issues/14) / [ViFi #402](https://github.com/ViFiLabs/protocol/issues/402) | Fixed. The factory admits currencies only against its immutable OracleGate and still requires a fresh rate and a bound proof request. Admission and issuer signing read the gate from the factory. | `7428d66` | [`Factory.t.sol`](../../test/Factory.t.sol) (`test_createCurrency_requiresAFreshAdmissionOnTheGate`). |
| [Cyfrin #16](https://github.com/Cyfrin/audit-2026-10-vifi/issues/16) / [ViFi #387](https://github.com/ViFiLabs/protocol/issues/387) | Fixed. With shares outstanding, `setFees` marks yield, accrues at the old rates, and uses the marked price when enabling the performance fee. The keeper must mark a pending venue loss first. | `98a9087` | [`vault/VifiUSDC.t.sol`](../../test/vault/VifiUSDC.t.sol) (`test_setFees_marksBeforeEnablingThePerformanceFee`, `test_setFees_accruesUnmarkedYieldAtTheOldPerformanceRate` and `test_setFees_marksYieldAndFundsThePricedEpochBeforeBookingFees`). |
| [Cyfrin #18](https://github.com/Cyfrin/audit-2026-10-vifi/issues/18) / [ViFi #397](https://github.com/ViFiLabs/protocol/issues/397) | Fixed. A newer unchanged oracle print refreshes freshness and keeps the movement already spent in the window. Deployment and retune proposals validate the window and freshness settings. | `ff8b471` | [`OracleGate.t.sol`](../../test/OracleGate.t.sol) (`test_poke_refreshesAnUnchangedPrintAfterBudgetRetune`). |
| [Cyfrin #19](https://github.com/Cyfrin/audit-2026-10-vifi/issues/19) / [ViFi #397](https://github.com/ViFiLabs/protocol/issues/397) | Fixed. Registration and every retune require the move budget to cover the band. | `fb8dcfe` | [`OracleGate.t.sol`](../../test/OracleGate.t.sol) (`test_registerCurrency_refusesBandAboveMoveBudget` and `test_setGuard_requiresTheBudgetToCoverTheBand`). |
| [Cyfrin #21](https://github.com/Cyfrin/audit-2026-10-vifi/issues/21) / [ViFi #388](https://github.com/ViFiLabs/protocol/issues/388) | Fixed. The entry fee and the aggregate epoch exit fee round up to a raw USDC unit. Mint sizing and deposit previews use the same rounding as execution. | `98a9087` | [`vault/VifiUSDC.t.sol`](../../test/vault/VifiUSDC.t.sol) (`test_fuzz_entryAndExitFeesRoundUp` and `test_mint_exactSharesWithFeesAndAssetDust`). |
| [Cyfrin #22](https://github.com/Cyfrin/audit-2026-10-vifi/issues/22) / [ViFi #334](https://github.com/ViFiLabs/protocol/issues/334) | Fixed. `requestRedeem` rejects the zero address and the vault itself as controllers before moving shares or opening an epoch. | `98a9087` | [`VifiUSDC.t.sol`](../../test/VifiUSDC.t.sol) (`test_requestRedeem_rejectsTheZeroController` and `test_requestRedeem_rejectsTheVaultAsController`). |
| [Cyfrin #25](https://github.com/Cyfrin/audit-2026-10-vifi/issues/25) / [ViFi #391](https://github.com/ViFiLabs/protocol/issues/391) | Fixed. An accepted print waits one hour before `OracleGate.rate` serves it. A newer print inside the hour replaces it only if it passes the band and the budget against the live rate, and keeps the first deadline. The OTC desk does not fill while a print is pending. `tauO` is unchanged. The publisher's gain inside its own transaction is gone. While a print waits, its rate is public, so anyone can still buy rwaFiat at the live rate during that hour; this window is an accepted residual (owner ruling, 2026-11-22). | Fix `9be844d`. Follow-up `cfd6121`. | [`PrintActivation.t.sol`](../../test/PrintActivation.t.sol) (all three tests, Base fork at `gamma` 20 bps), [`OracleGate.t.sol`](../../test/OracleGate.t.sol) (`test_publishRate_aPublisherCannotPriceItsOwnTransactionAtAnOlderPrint`, the activation tests and `OraclePendingInvariantTest`) and [`Otc.t.sol`](../../test/Otc.t.sol) (`test_expansion_fallsThroughWhileAPrintIsPending`). |
| [Cyfrin #26](https://github.com/Cyfrin/audit-2026-10-vifi/issues/26) / [ViFi #391](https://github.com/ViFiLabs/protocol/issues/391) | Fixed. `OracleZk` orders a proof against the gate's newest accepted print, pending or live, so a rejected stored print no longer blocks an older proof. A proof at or before the pending print reverts. | `9be844d` | [`OracleZk.t.sol`](../../test/OracleZk.t.sol) (`test_publishRate_aRejectedPrintDoesNotBlockAnOlderProof`, `test_publishRate_aRejectedNewerProofDoesNotStallATwoStepMove` and `test_publishRate_refusesAProofOlderThanThePendingPrint`). |
| [Cyfrin #27](https://github.com/Cyfrin/audit-2026-10-vifi/issues/27) / [ViFi #391](https://github.com/ViFiLabs/protocol/issues/391) | Fixed. Binding a proof request deletes the stored print and a pending print still inside its delay, and gives back its charge from the open window that holds it. The live rate and its clock are kept, including a pending print whose delay has passed. | `9be844d` | [`OracleGate.t.sol`](../../test/OracleGate.t.sol) (`test_bindProofRequest_aRetiredPrintIsNeverJudged`, `test_bindProofRequest_aRetiredPrintCannotDelayTheStaleFallback`, `test_bindProofRequest_dropsAPendingPrintFromTheRetiredSource`, `test_bindProofRequest_atTheActivationBoundary` and `test_bindProofRequest_takesNoChargeBackFromAnEndedWindow`). |
| [Cyfrin #34](https://github.com/Cyfrin/audit-2026-10-vifi/issues/34) / [ViFi #395](https://github.com/ViFiLabs/protocol/issues/395) | Fixed. A stretch below the theta floor saves its net breach time, capped at the grace window. Time above the floor runs the saved total down at half rate, rounded up once per stretch above, and the record clears at zero. A dip that lasts no time cannot close a currency that has spent time above the floor since its last stretch below. When a full grace window is on record, a dip held for half the time spent above the floor since, rounded up, still closes it; its profit comes from the termination lock reading spot `rho` (issue #374). Pause handling is unchanged. | `7b11b22` | [`Termination.t.sol`](../../test/Termination.t.sol) (`test_enforceTermination_aFlashDipAfterADayOfRecoveryCannotClose`) and [`ThetaClock.t.sol`](../../test/ThetaClock.t.sol) (`test_due_aFreshDipAfterOneSecondOfRecoveryIsNotDue` and `ThetaClockInvariantTest`). |

## ViFi #393 verification

- Both expansion regressions failed on `47de00c` and passed with the fix. A depth-addition regression confirms that hub-funded issuance uses the same crossing.
- Foundry 1.8.7 passed 62 focused tests. The stateful expansion campaign ran 640 calls with zero handler reverts. Exact-output tests check agreement with exact-input settlement at 0 and 20 bps, plus an expansion with a partial OTC fill.
- The Python bisection tests cover both funding directions. The MSML comparison at `835fe7f` reached both crossings and the headroom limit over 2,000 cases, with a worst relative expansion error of `4.754e-16`.
- PR-profile gas snapshots were refreshed for the Universal Router and contraction benchmarks. Routed expansion used 161 fewer gas units for exact input and 34 fewer for exact output.
- `MetaVifi` runtime grew from 24,537 to 24,739 bytes (+202), 163 bytes above EIP-170. `MetaVifiHarness` grew by 200 bytes and `VARQLib` grew by 329 bytes. Runtime size recovery is tracked by the fix plan after PR #379 is rebased.

## ViFi #393 follow-up verification

- All three headroom boundary tests passed under the PR profile. The fixture opened with one RT in supply and one dollar in headroom, then varied the subsidy needed to reach the crossing by exactly one WAD wei on either side.
- The PR-profile bytecode snapshot test passed with `FORGE_SNAPSHOT_CHECK=true`. Both snapshot files record `MetaVifi` at 24,739 bytes. The harness measures 24,772 bytes and `AycLib` measures 6,951 bytes.
- The full tracked PR suite passed 899 tests and recorded 35 failures. The failures were 32 RPC errors, both deferred EIP-170 assertions, and a revert in `LambdaInvariantTest.setUp`. The ignored local PoC directory was excluded from both runs.
- The coverage run passed 811 tests and recorded 34 failures. It measured 95.5% of `src/` lines (2,753 of 2,884) with `FORGE_ALLOW_FAILURE=true` to collect coverage from the tests that ran. The run reported 33 RPC failures and one vault-claim revert. A standard `make coverage` run exited on RPC failures before writing coverage.

## ViFi #393 closing checks (2026-11-20)

- The prior coverage failure in [`VifiUSDCIntegration.t.sol`](../../test/vault/VifiUSDCIntegration.t.sol), `test_claim_realCoreSuspendsImpairedReservations`, logged `EvmError: Revert` with no decoded reason. The isolated test passed on `47de00c` in a detached worktree and on `61f046d` under identical default coverage settings.
- The PR profile passed 1,342 tests. The only two failures were the deferred EIP-170 assertions for `MetaVifi` (24,739 bytes) and `MetaVifiHarness` (24,772 bytes).
- `make coverage` passed all 1,337 tests and measured 99.1% line coverage in `src/` (2,859 of 2,884). Both full runs completed without RPC failures.

## ViFi #401 verification

- On `47de00c`, the funded swaps settle and move the book. The regression passed with the guard under default coverage settings. Both swap directions and both exact modes return the wrapped `CurrencyTerminated` error. The tests check unchanged reserves and token balances, successful live swaps, and caller authorization.
- The focused PR profile passed 104 tests across the ssAMM, rwaFiat, termination claims, and snapshot checks. The new invariant ran 1,500 handler calls with zero reverts. Tests exercise liquidity requests and releases, active and pending book claims, rent and fiat claims, and sweeps after termination.
- PR-profile snapshot results matched the committed values. `MetaVifi` runtime bytecode matched byte for byte at 24,739 bytes. `TerminationLib` grew from 7,854 to 7,894 bytes (+40).
- The funded PR-profile follow-up checks the wrapped swap error directly. The fixture flags any attempt to settle either input leg. All four requests returned the wrapped termination error, the reserves and balances stayed intact, and 1,500 invariant calls completed with zero handler reverts. The router holds both assets and settles via its own ERC-20 transfers.

## ViFi #402 verification

- On `47de00c`, `createCurrency` admits a foreign rate source, as shown by the source excerpt in Cyfrin's report. The new regression requires the four-argument factory constructor introduced by the fix. The baseline has a three-argument constructor, so the new regression cannot compile against it. [Cyfrin #14](https://github.com/Cyfrin/audit-2026-10-vifi/issues/14)
- The factory regression rejects a substitute rate contract and a second, fresh and bound OracleGate, then admits the currency against the pinned gate. Separate tests reject a codeless constructor dependency and verify that the proposal uses the pinned gate.
- The focused PR run passed 212 tests, and all 13 Universal Router tests passed with snapshot checking enabled. `make coverage` passed 1,351 tests and measured 99.2% line coverage in `src/` (2,868 of 2,892).
- The PR-profile runtime snapshot measures `ViFiFactory` at 10,977 bytes, up from 10,788 bytes. The Universal Router gas snapshots matched their recorded values.

## ViFi #397 unchanged-print verification (Cyfrin #18)

- The ordinary same-rate refresh regression failed on `47de00c` and passed with the fix under default coverage settings. The current window retains its spent movement, a positive move still obeys the budget, and advancement to the next window resets the accumulator.
- The focused PR suites passed 60 tests after using the Foundry timestamp getter in the invariant fixture. The invariant completed 1,500 calls with zero handler reverts. The deployment resolver and proposal builder reject excessive combined timing, accept equality, and accept all six shipped currency configs.
- PR-profile snapshots were refreshed. `OracleGate` runtime grew from 5,956 to 5,959 bytes (+3).

## ViFi #397 band-limit verification (Cyfrin #19)

- The registration and retune regressions failed on `47de00c` and passed with the validator under default coverage settings. The tests cover the paired retune, both individual setters, and equality between the band and its budget.
- The combined focused PR run passed 94 tests, including the currency admission suite and 10,000 fresh-window fuzz cases. The stateful retune and refresh campaign completed 1,500 calls with zero handler reverts.
- The PR-profile gas snapshots were refreshed. This finding grew `OracleGate` from 5,959 to 5,996 bytes (+37).

## ViFi #334, #388 and #387 verification

The baseline results below were recorded in the review on `47de00c`.

- The Cyfrin #22 regressions failed because both requests went through and moved the owner's shares. The baseline lacks `Vault__InvalidController`, so the port matched the revert data using `bytes4(keccak256("Vault__InvalidController(address)"))` and the controller argument.
- The Cyfrin #21 regressions failed because the baseline floors the fees.
- The Cyfrin #16 regressions failed because `setFees` does not mark yield.
- `VifiUSDCAuditInvariantTest` failed its controller, fee rounding, and pre-activation yield properties.

With the fix:

- Both controller refusals preserve the owner's balance and the open epoch. An authorized operator can still request for a valid third-party controller, who can collect the payout.
- Entry and exit fee fuzz tests cover rates from zero to the cap. An epoch with one raw USDC unit of gross proceeds has a zero obligation after the fee and lets the queue advance. A later strike still excludes a funded, uncollected earlier obligation from NAV.
- Fee-setting tests cover activation after unmarked yield, a rate increase after unmarked yield, an earlier high-water mark, an unmarked loss, and configuration before the first deposit. The outstanding-epoch regression checks that `setFees` marks yield and accrues at the old rate, preserves the struck price and obligation, and reserves available float before booking queued fees.
- `test/VifiUSDC.t.sol`, `test/vault/VifiUSDC.t.sol` and `test/vault/VifiUSDCAuditInvariant.t.sol` passed 94 tests under the PR profile. The initial vault snapshot check passed 42 tests, and all 43 passed after the outstanding-epoch case was added. The PR invariant campaign completed 1,500 calls with zero handler reverts.
- `make coverage` passed all 1,362 tests with 99.2% line coverage in `src/` (2,873 of 2,897).
- The PR-profile runtime snapshot measures `VifiUSDC` at 16,374 bytes, down from 16,441 bytes.

## ViFi #395 verification

The baseline results below were recorded in a detached worktree on `47de00c`, with the two new test files copied in. No symbol needed porting.

- The Cyfrin #34 regression `test_enforceTermination_aFlashDipAfterADayOfRecoveryCannotClose` failed: the expansion and the door in one call returned `Closed`, because the saved total kept its full grace window through the day above the floor. `test_enforceTermination_aFreshDipAfterRecoveryDoesNotClose` failed the same way after one second above.
- Six other door tests failed on the rule change: the record did not run down or clear, and a two-second lift delayed the close by two seconds instead of three. In all, 8 of 30 door and theta tests failed and 22 passed.
- `ThetaClock.t.sol` passed 11 tests and failed 23. The failures cover the half-rate run-down, the cap, the clear at zero, rounding once per recovery, the per-second model, the split-history fuzz and all five invariants.
- The tests that passed on both commits check behaviour that must not change: a continuous breach is due exactly at the grace window, a lift and a dip at one timestamp run nothing down, the record opens at the crossing, and pauses inside one stretch below the floor toll the union of both scopes once.

With the fix:

- The PR profile passed all 34 `ThetaClock.t.sol` tests and all 125 `Termination.t.sol` tests. With the keeper, ssAMM liquidity, governance gate and pause suites, 287 tests passed.
- The per-second model fuzz and the split-history fuzz each ran 10,000 cases of 48 actions. The split history syncs in the middle of every wait and renews each pause to its own deadline, and the net time and due result did not change.
- The stateful clock campaign completed 1,500 calls with zero handler reverts. It checks net time and the due result against an independent per-second model, the cap, the clear at zero, and that a zero-second dip after a recovery is never due.
- `make coverage` on a clean checkout of `7b11b22` passed all 1,382 tests with 99.1% line coverage in `src/` (2,880 of 2,905). `ThetaClockLib` and `TerminationLib` have full line coverage.
- `TerminationLib` runtime grew from 7,894 to 8,304 bytes (+410). `MetaVifi`, `VifiKeeper` and `ssAMMHook` runtime bytecode did not change.

## ViFi #391 verification

The committed regressions use symbols that do not exist at `47de00c` (the pending fields, `ACTIVATION_DELAY`, `lastAcceptedPublishedAt`, `isPending` and the new error), so they cannot compile there. A port of each regression that uses only symbols present at `47de00c` ran in a detached worktree. It matches the new error by its exact selector bytes, `bytes4(keccak256("OracleZk__ClaimEpochNotCurrent(uint32,uint32)"))`, and uses a literal one-hour delay. All ten ported tests failed on `47de00c` and passed with the fix.

- Cyfrin #11: a claim that the retired witness signed for its old epoch published, and its rate (141.9) was stored and accepted.
- Cyfrin #25, oracle fixture: an older reading 10% above genesis priced the publisher's own transaction (141.9 instead of 129).
- Cyfrin #25, Base fork at `gamma` 20 bps with a fee-free ssAMM: a reading 1% high returned 19,991.92 USDC on a 20,000 USDC round trip, against 19,920.08 when the newer reading lands first. A reading 0.2% low returned 19,905.68. A reading 5% high bought 7,270,994.59 cNGN for 5,000 USDC through the ssAMM, against 6,951,852.81. At 20 bps the audit report's 5,000,000 USDC round trip at a 0.2% dip reverts with `ExerciseShortfall` on `47de00c`, so the regression uses 20,000 USDC.
- Cyfrin #26: the older in-band proof reverted with `OracleZk__ProofNotNewer` behind the rejected newer print, in both of the report's sequences.
- Cyfrin #27: the retired print stayed stored after the rebind (171.699), a poke at the `tauO` edge accepted it, and a new-source proof signed before it reverted with `OracleZk__ProofNotNewer`.

With the fix:

- A trade between two publications in one transaction prices at the live rate. On the fork, the round trip at readings 0.2%, 1%, 5% and 10% below and 1%, 2%, 5% and 10% above, and the ssAMM buy at 5% and 10% above with 5,000, 9,000 and 20,000 USDC, return exactly what the newest-first order returns, and no round trip returns more than it put in.
- Unit tests on the oracle fixture cover the instant before and at the deadline, a late commit that starts the clock at the deadline, a replacement that keeps the first deadline and takes back the replaced charge, a replacement across a window rollover, a move beyond the live band that waits a second delay, a replacement refused on the budget, an unchanged print that supersedes a pending one, staleness counted from activation, a retune during the delay, and a rebind before, at and after the deadline and after the window ended.
- `test_fuzz_poke_theLiveRateNeverStepsBackInPublicationTime` ran 10,000 cases of 24 prints each, in any order and at any age. The stateful campaign `OraclePendingInvariantTest` publishes real proofs through `OracleZk`, singly and in pairs inside one delay, with pokes, waits and rebinds. It ran 1,500 calls with zero handler reverts. It checks that a window's total stays within its budget, that each change of the served rate is within one band, that the pending print stays in band of the live rate with a matching charge, and that the served rate never moves back in publication time. The Cyfrin #18 zero-move campaign also ran 1,500 calls with zero reverts.
- The OTC desk falls through while a print is pending on the real gate, also after the deadline until a poke commits the print, and both exact-output doors do too.
- The PR profile passed 360 of 362 tests across the oracle, OTC, admission, factory, lens, funding, routing, deployment, keeper and fee suites. The two failures are the deferred EIP-170 assertions for `MetaVifi` (24,739 bytes) and `MetaVifiHarness` (24,772 bytes). The gas snapshots were re-recorded: `OracleGate.rate` and `ViFiLens.oR` +2,270, `ViFiLens.lambda` +2,522, the two USDC-to-cNGN Universal Router routes +2,522 and +3,044, and `OracleZk.publishRate` +8,180 over both commits.
- The coverage recipe on a clean worktree at `9be844d` ran 1,413 tests: 1,412 passed. It measured 99.2% of `src/` lines (2,931 of 2,956). `OracleGate`, `OracleGateStorage`, `OracleZk` and `OracleZkStorage` have full line coverage. The one failure was `GovernanceGatesTest.test_roleMatrix_everyStateChangingExternalIsClassified`. Its FFI script reads a build artifact by a path relative to the checkout, which the out-of-tree coverage run did not write, and the test passed in a normal run on the same worktree. The coverage run left one new branch untested: a pending charge whose window a retune had already rolled. Follow-up `cfd6121` tests it for a replacement and for a rebind.
- Runtime bytecode under the PR profile: `OracleGate` 5,996 to 7,542 bytes (+1,546), `OracleZk` 8,102 to 8,395 (+293, of which +171 is the epoch check), `OtcLib` 5,397 to 5,313 (-84). `MetaVifi`, `VARQLib`, `ViFiLens`, `ViFiFactory` and `VifiKeeper` did not change.
