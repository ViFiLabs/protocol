# Pre-fix proofs for the Cyfrin remediation

`REMEDIATION.md` says that the regression for each finding below fails on the old code and passes on the fix.
For several of them the committed test cannot compile on the parent commit, because it names symbols that the fix
adds, and the proof was a port that was never committed. This folder commits the ports and the logs of the runs,
so a reader can replay each proof from the repo.

Everything here was run on 2026-12-21 with forge 1.8.1 [T: `forge --version` in each log header]. `REMEDIATION.md` is
frozen and is not edited. This folder adds evidence only: there is no change in `src/` or `test/`.

## Results

"Old" is a detached worktree at the parent of the fix. "New" is the committed test on the fix commit or on `main`
(`f1989009`). A "port" is a file in this folder; "copy" means the committed test file of the fix commit was copied
unchanged into the parent worktree and compiled there. Each log is in [`logs/`](logs/).

| Finding | Fix commit | Parent | Committed regression | Port or copy | Old result: the failing line | New result |
|---|---|---|---|---|---|---|
| #3 | `722ded0` | `674780c` | `OtcPricing.t.sol::test_cyfrin3_mintThenSellToTheDeskReturnsNoMoreThanPaid` | port [`OtcPricingPort.t.sol.txt`](OtcPricingPort.t.sol.txt) | FAIL `the mint and the sale return no more than was paid in: 1043302771 > 1000000000`: the sale returned 1,043.302771 USDC for 1,000 paid in | pass on `722ded0` ([`otc_fix`](logs/otc_fix.log)) and on `main` ([`main_otcpricing`](logs/main_otcpricing.log)) |
| #6 | `722ded0` | `674780c` | `OtcPricing.t.sol::test_cyfrin6_routedBuyerGetsAtLeastTheMintPathLessTau` | same port | FAIL `no worse than the mint path less one band: 135030738329467594443909800000 < 138441121046587365214275670140`: the desk gave 13,503,073.83 FT against 13,857,970.07 on the mint path, 2.56% fewer | same as #3 |
| #7 | `722ded0` | `674780c` | `OtcPricing.t.sol::test_cyfrin7_stalePostLoopEndsAtOrBelowZero` | same port | FAIL `a trip returns no more than it paid: 2065194623 > 2000000000`: 2,065.194623 USDC back on a 2,000 USDC trip | same as #3 |
| #9 | `722ded0` | `674780c` | `OtcPricing.t.sol::test_cyfrin9_wrongPrintDoesNotOpenTheReverseDoor` | same port | FAIL `a wrong print does not open the reverse door: 29171024945 != 40000000000`: the hub fell from 40,000 to 29,171.024945 USDC | same as #3 |
| #5 | `a26e615` | `f88a040` | `OracleGate.t.sol::test_resetAnchor_recoversAStepBeyondTheWidestBand` | port [`OracleGateResetPort.t.sol.txt`](OracleGateResetPort.t.sol.txt) | FAIL `the Curator has a call that re-anchors the gate`: `resetAnchor` does not exist. The steps before it pass on the old code: the 66% step is refused for four days and the currency is stale | pass on `main` ([`main_oraclegate`](logs/main_oraclegate.log)) |
| #11, round 1 | `c9798ff` | `2a1798c` | `OracleZk.t.sol::test_publishRate_refusesAClaimSignedForARetiredEpoch` | port [`OracleZkEpochPort.t.sol.txt`](OracleZkEpochPort.t.sol.txt) | FAIL `nothing is stored: 141900000000000000000 != 0`: the claim signed for the retired epoch published and its rate, 141.9, was stored | pass on `main` ([`main_oraclezk`](logs/main_oraclezk.log)) |
| #11, round 2 | `9c861d2` | `976798f` | `OracleGate.t.sol::test_poke_doesNotJudgeAPrintOfARetiredEpochAfterTheWindowRolls`, `::test_poke_aRetunedBandDoesNotRevivePrintOfARetiredEpoch`, `::test_resetAnchor_cannotAdoptAPrintOfARetiredEpoch`; `OracleZk.t.sol::test_latestPrint_readsAsNoPrintOnceTheEpochRotates` | port [`OracleEpochRotationPort.t.sol.txt`](OracleEpochRotationPort.t.sol.txt) | 4 of 4 FAIL, among them `a print of a retired epoch must not be accepted` and `a retired-epoch print reads as no print: 148350000000000000000 != 0` | pass on `main` (`main_oraclegate`, `main_oraclezk`) |
| #25 | `9be844d` | `c9798ff` | `OracleGate.t.sol::test_publishRate_aPublisherCannotPriceItsOwnTransactionAtAnOlderPrint` | port [`OraclePrintOrderPort.t.sol.txt`](OraclePrintOrderPort.t.sol.txt) | FAIL `the older print does not price the transaction: 141900000000000000000 != 129000000000000000000` | pass on `main` (`main_oraclegate`) |
| #26 | `9be844d` | `c9798ff` | `OracleZk.t.sol::test_publishRate_aRejectedPrintDoesNotBlockAnOlderProof` | same port | FAIL `OracleZk__ProofNotNewer(1700003600, 1700007200)`: the older in-band proof reverts behind the rejected newer print | pass on `main` (`main_oraclezk`) |
| #8 | `c652b5c` | `4f82b47` | `ssAMMLiquidity.t.sol::test_swap_refusesTerminatedCurrencyInBothDirectionsAndModes` and `::invariant_terminatedBookRejectsSwapsAndPreservesReserves` | copy of `test/ssAMMLiquidity.t.sol` from `c652b5c` | 2 of 2 FAIL: `all swaps revert with the wrapped termination error: 0 != 4` (no swap reverted) and `swap must revert with the wrapped termination error` | pass on `c652b5c` ([`ssamm_term_fix`](logs/ssamm_term_fix.log)) and on `main` ([`main_ssamm`](logs/main_ssamm.log)) |
| #4, defect 2 (admitted rate range) | `976798f` | `317c2c4` | `OracleGate.t.sol::test_registerCurrency_refusesRatesOutsideTheAdmittedRange`, `::test_fuzz_registerCurrency_admitsExactlyTheOpenRange`, `::test_poke_refusesAPrintOutsideTheAdmittedRange` | port [`OracleGateRangePort.t.sol.txt`](OracleGateRangePort.t.sol.txt) | 3 of 3 FAIL: a rate far below the floor registers (the fuzz counterexample is 15,552,000 wei), and a print at the ceiling is accepted (`an out-of-range print is refused`) | pass on `main` (`main_oraclegate`) |
| #4, defect 4 (exact exit root) | `976798f` | `317c2c4` | `ExitMath.t.sol`, 24 tests | copy of `test/ExitMath.t.sol` from `976798f` | 10 of 24 FAIL, for example `never above the exact root: 425000000000000000000000 > 63579192629975992412796` in `test_optimalR_lowRateWitnessIsExact` and `one wei short of the reserve: 1000000000000000000000 != 999999999999999999999` | 24 of 24 pass on `976798f` ([`exitmath_fix`](logs/exitmath_fix.log)); 23 of 24 on `main`, see Observations |
| #39, holders' cut | `e3f8e30` and `c001272` | `b32f224` | `HolderCutPriority.t.sol`, 8 tests, among them `test_poc_theRedeemerIsPaidAtOnceAndTheVfiatHolderBearsTheCut` | none: `b32f224` is the commit that adds the tests, and it is the parent of `e3f8e30` | 8 of 8 FAIL, among them `the redeemer can claim all it was owed: 0 != 99050148885` | `e3f8e30`: 6 of 8 pass, and the two manager-purse tests pass from `c001272` (8 of 8, [`holdercut_fix2`](logs/holdercut_fix2.log)); `main`: 10 of 10 ([`main_holdercut`](logs/main_holdercut.log)) |

## How to replay a row

Run in the repo, with a main checkout whose `lib/` is at the pins of `HEAD`.

1. Check that the lib pins of the parent equal the pins of the main checkout: `git ls-tree <parent> lib/` and
   `git ls-tree HEAD lib/` print the same lines. They did for every commit below (a script compared them before each
   run). `lib/reclaim-contracts` is vendored and comes from the commit.
2. `git worktree add --detach ../wt <parent>`. In `../wt/lib`, replace each submodule directory except
   `reclaim-contracts` with a symlink to the same name in the main checkout's `lib/`. There is no `.env`.
3. For a port: `cp audit/cyfrin-2026-10/prefix-proofs/<Port>.t.sol.txt ../wt/test/<Port>.t.sol`. For a copy:
   `git show <fix>:test/<File>.t.sol > ../wt/test/<File>.t.sol`.
4. From inside `../wt`: `FOUNDRY_PROFILE=pr RPC_BASE=https://mainnet.base.org RPC_BASE_SEPOLIA=https://sepolia.base.org forge test --isolate -j 2 --code-size-limit 500000 --match-path test/<file> -vv`.
   Add `--match-test <name>` to pick tests. The seed is the `0x5649` of `foundry.toml`. `FORGE_SNAPSHOT_CHECK` is
   not set, because snapshot drift on an old commit is not what the run measures.
5. Remove the symlinks in `../wt/lib`, then `git worktree remove --force ../wt`.

The committed test of the "new" column runs the same way in a worktree at the fix commit, or in a checkout of `main`.
The OTC runs fork Base at block 50,753,601 [T: printed in `logs/otc_old.log`].

## What each port changes

A port keeps the assertions of the committed test. It drops or replaces only what names a symbol that the parent
does not have. The ports were replayed from the committed `.txt` files, so the logs are those of the files in this
folder.

- `OtcPricingPort.t.sol.txt` (#3, #6, #7, #9): the parent has one Allocator premium over the oracle rate and no
  `setOtcPrices`. The fixture is the one of `OtcDeskFixture.sol` at `722ded0`, and `_post(pFwd, pRev)` is mapped to
  `setOtcPremiumLimit` with the posted price less the oracle rate, which puts the old fill price at the posted
  price. Dropped: in #3, the check that the forward door is off and the check that the desk stays shut (the parent has
  no separate doors); the second #6 test, which posts half the street price and has no premium to map to. The
  mapping is written here; `REMEDIATION.md` says only that the post was mapped to the single premium. The measured
  figures match the ones that `REMEDIATION.md` records for #3 (1,043.30 USDC for 1,000), #7 (2,065.19 for 2,000) and
  #9 (hub 40,000 to 29,171.02); #6 is "about 2.5%" there and 2.56% here.
- `OracleGateResetPort.t.sol.txt` (#5): the reset is called by its raw selector,
  `bytes4(keccak256("resetAnchor(bytes32,uint256,uint256)"))`, and must succeed. The `AnchorReset` event check is
  dropped.
- `OracleZkEpochPort.t.sol.txt` (#11, round 1): the new error is matched by `bytes4(keccak256("OracleZk__ClaimEpochNotCurrent(uint32,uint32)"))`.
- `OraclePrintOrderPort.t.sol.txt` (#25, #26): a literal one hour stands in for `ACTIVATION_DELAY`, the live
  `acceptedPublishedAt` stands in for `lastAcceptedPublishedAt`, and the pending-print assertions and `activate` calls
  are dropped, because the parent has no pending print.
- `OracleGateRangePort.t.sol.txt` (#4, defect 2): the bounds are the literals of the committed test. The reject reason
  is compared as the number 7, and the `PrintRejected` emit check is dropped, because the parent enum has no
  `OUT_OF_RANGE`.
- `OracleEpochRotationPort.t.sol.txt` (#11, round 2): verbatim bodies and helpers; every symbol exists at the parent.

## Observations

- `ExitMath.t.sol` has one red test on `main` (`f1989009`): `test_fuzz_optimalR_matchesTheExactRootOverTheAdmittedRates`
  fails under `FOUNDRY_PROFILE=pr` and the `0x5649` seed at run 8,584 of 10,000 with
  `and at most one wei below it: 99999998999958607181115331 < 99999998999958607181115512`
  (raw fuzz inputs `exitF = 1e26`, `xR = 4869338171`, `yF = 3504`, `pR = 1e33`, before the test bounds them; the
  [`main_exitmath`](logs/main_exitmath.log) and [`main_exitmath_rerun`](logs/main_exitmath_rerun.log) runs agree).
  The assertion that the root is never above the exact root passed. The test's draws were changed on 2026-12-21 by
  `c6e7c42f`, which added a dust draw for `xR` and `yF`; the same file passes 24 of 24 at `976798f`. This is not part
  of the proof for defect 4, which is the never-above direction. Whether the one-wei tightness holds for a dust `xR`
  is a question for the owner of `c6e7c42f`.
- At `e3f8e30` two of the eight holders' cut tests (`test_collectManagerFee_isPaidInsideTheClaimsAndWaitsPastThem` and
  `test_deepTail_twoRedeemersOfOneEpochAreFrozenInEitherOrderAndTheHoldersGetNothing`) still fail, because the manager
  purse rule is the next commit, `c001272`. The fix for #39 part two is the two commits together.

## Not covered here

A finding that the table does not name keeps the proof that `REMEDIATION.md` records. This folder adds no proof for
#2, #34, #1, #4 claim A, #4 defects 1 and 3, #10, #23 or #24. A pre-fix run shows that a test fails on the old code.
It does not show that the fix is complete. No mutant, coverage or snapshot run was made.
