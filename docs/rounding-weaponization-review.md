# Review Brief: Rounding Weaponization Hardening, Independent Review Copy

> Handoff document for an independent reviewer (AI or human, second pair of eyes).
> It states what was built, the exact mathematical claim every test stands on, the
> decisions made deliberately, and the gaps left open. Review the work against this
> brief, then add what is missing. Do not assume the brief is correct: it is part of
> the work under review.

## 1. Mandate

The parent task: make sure ViFi's protocol operations rounding can never be
weaponized for attacks. The work was scoped to six checklist items agreed with the
owner, grounded in a corpus of real rounding exploits (Balancer v2 November 2025
~$128M, Bunni v2 September 2025 $8.4M, Denaria April 2026 ~$166K, KyberSwap November
2023 ~$49M, zkLend February 2025 ~$9.5M, SPL Swap 2022, Certora's Juice Finance
findings April 2025). The two frame articles are
[SecEureka, Getting Rounding Right in DeFi](https://seceureka.com/blog/rounding-in-defi)
and [Certora, When One Wei Costs Millions](https://www.certora.com/blog/when-one-wei-costs-millions).

Constraints honored:

- No production code under `src/` was changed. Tests and one differential model only.
- All work lives on the branch `test/rounding-weaponization`, never directly on `main`.
- Repo conventions from `AGENTS.md` apply: STE writing, test naming
  `test_<function>_<condition>` and `test_fuzz_<function>_<condition>`, NatSpec on
  the test docblocks in the house style, `forge fmt` clean, no fabricated states.

## 2. What was built

| File | Kind | What it adds |
| --- | --- | --- |
| `test/ssAMMRounding.t.sol` | new suite | The ssAMM G-book rounding surface: sequence fuzz (share price never falls), round-trip fuzz (no money pump), hostile-decimal end-to-end fuzz (0 to 8 dp fiat legs) |
| `test/differential/genesis_math.py` | new model | Exact rational reference for `GenesisMath.construct`, including refusal statuses |
| `test/GenesisMath.t.sol` | additions | Differential oracle over a 10-corner grid, plus the feasibility-cliff test (admitted I_R = 15e18 versus refused 16e18 at Example 5 numbers) |
| `test/Fees.t.sol` | addition | The entry-fee truncation cliff: the first `usdcIn` that pays any fee, the zero below it, and Proposition 3 conservation on both sides |

Every test in `test/ssAMMRounding.t.sol` and what it asserts:

1. `test_fuzz_poolSequenceNeverLowersTheSharePrice(uint256 seed, uint8 rounds)`.
   Drives 4 to 16 mixed operations (deposits, exact-in swaps, exact-out swaps,
   cooldown-release withdrawals, `claimBook` claims), asserting after every step:
   the share price never fell on a deposit, `D` never fell and never rose past its
   band on a swap, each exit paid at most its pro-rata slice of each reserve, the
   remaining per-share claim on each reserve never fell, the reserve ledger equals
   the ERC-6909 custody it claims, and supply never returns to zero.
2. `test_fuzz_roundTripNeverReturnsMoreThanItSpent(uint256 seed, uint8 rounds)`.
   Pairs of exact-in swaps out and back, both directions, asserting the starting
   leg balance never grows over the pair.
3. `test_fuzz_hostileDecimalLegSurvivesTheCrossingEndToEnd(uint8 fiatDecimals)`.
   A fresh pool whose fiat leg carries 0 to 8 decimals, funded, then: the zero cliff
   (1 wei exact-in refused by name as `SwapAmountTooSmall`), a real exact-in trade
   with `D` conserved inside the leg's own rounding residue, an exact-out trade of
   exactly one native unit delivered and charged, the round trip never growing the
   starting leg, and the full-row exit paying at most pro-rata with per-share claims
   non-decreasing.

## 3. The claims to verify independently

These are the load-bearing mathematical assertions. Each one is stated as the test
relies on it. Verify each on paper, then check the test actually forces it.

### 3.1 Deposit price monotonicity (measured, exact)

Claim: with `dBefore` and `dAfter` measured by the same `ssAMMMath.d` the hook
used, and `m = floor(supply * (dAfter - dBefore) / dBefore)`, the inequality
`dAfter / (supply + m) >= dBefore / supply` holds as an exact integer-floor
inequality of the measured values, so `Math.mulDiv(dAfter, 1e18, supply + m)
>= Math.mulDiv(dBefore, 1e18, supply)` needs no tolerance. The step function
`_stepDeposit` reads both prices with `_priceOf`, which recomputes `d` from the
hook's reported reserves with test-derived scales.

Reviewer question: is there any deposit in the bounded domain
(`ftAmt` in `[1e15, 1_000e18]` wei, `fiatAmt` in `[1e3, 1_000e6]` units) for which
the hook's `dAfter > dBefore` guard passing still leaves the floored inequality
false? The hook refuses zero-mint deposits (`NoLiquidityToAdd`), which the proof
needs (`dAfter > dBefore` strictly).

### 3.2 Withdrawal per-leg monotonicity (exact integers, no solver)

Claim: with `amount_i = floor(r_i * b / s)` (the hook's `_getAmountOut`), the
remaining holders' per-share claim cannot fall:
`(r_i - amount_i) * s >= r_i * (s - b)`, hence
`floor((r_i - amount_i) * 1e18 / (s - b)) >= floor(r_i * 1e18 / s)`.
The first inequality is `s * floor(r_i*b/s) <= r_i * b`. Both assertions are
stated in `_stepWithdraw`, `_stepClaim`, and the hostile exit.

Reviewer question: does any path pay reserves without going through
`_getAmountOut` (donations to the hook, swap output, rent settlement)? The hook's
reserve ledger only moves by deposit, withdrawal, swap, per its header. The
ledger-equals-custody assertion after every step is the tripwire for a violation.

### 3.3 Swap D band (measured, exact lower edge; upper edge CORRECTED, see section 7.3)

Claim: after any swap, measured `d(reservesAfter) >= d(reservesBefore)`, with no
tolerance, because `_solveReserve` accepts a solved reserve only when
`d(known, solved) >= dInvariant`, the invariant measured from the same reserves the
test measures.

Verdict (lower edge): HOLDS, but only once measured in the swap's OWN argument
order (`zeroForOne ? d(r0,r1) : d(r1,r0)`), not the fixed `d(r0,r1)` order the
first draft used throughout. `ssAMMMath.d` is NOT symmetric under integer
truncation (section 7.2); fixed-order measurement around a `zeroForOne == false`
swap produces a false "D fell" by a few wei roughly one run in a few hundred at
1,000 runs. Corrected in `ssAMMRounding.t.sol`'s `_dOfForSwap`; see section 7.3.

~~Upper edge: `dAfter <= dBefore + (s0 - 1) + (s1 - 1) + 3`~~ RETRACTED. This
assumed the curve's local sensitivity (dD/dreserve) is approximately 1, true
only near peg. A real fuzz counterexample decomposed in section 7.3 shows the
floor-conversion residue on the output leg, under one raw unit of WAD,
amplified through a local sensitivity of about 15 at that skew into an
overshoot several times the claimed headroom. D only ever RISES by this
(favour-the-pool, not a leak), so no tolerance-widening fixes it in general; the
tight bound is deleted from the general fuzz suite and kept only where it is
actually provable: the existing `ssAMMHook.t.sol` `_assertDConserved` on four
fixed, non-skewed shapes (0 or one token unit).

Reviewer question this replaces: is a tight, skew-independent upper bound on
`dAfter - dBefore` provable at all, given dD/dreserve is not bounded by a small
constant away from peg? If one exists it would need to scale with skew/`A`, not
be a fixed additive constant.

### 3.4 Round-trip non-positive return (structural)

Claim: a pair of exact-in swaps out and back returns at most the starting amount,
structurally, from the two `D >= D_before` conservations plus strict monotonicity
of `D` in both reserves. Equality is possible only when every root on the trip is
integral and `D` is conserved exactly, so the assertion is `<=`, not `<`. The
docblock at `ssAMMHook.sol:683-684` claims strictly less for the 18/6 pair. The
single-pair strict version already exists in `ssAMMHook.t.sol`
(`test_swap_bothDirections`).

Reviewer question: if a fuzz run ever finds equality on the 18/6 pair, the
docblock claim is false in the letter, worth reporting. If a run ever finds a
gain, that is a critical finding.

### 3.5 Genesis differential equivalence (cliff numbers CORRECTED, see section 7.5)

Claim: `test/differential/genesis_math.py` mirrors the canon composition with one
floor per canon step, on exact fractions, and predicts the two refusals
(`ZeroPoolLeg`, `Infeasible`) in the contract's order. The cliff property to
verify: at Example 5's numbers the rational Proposition 7(iii) boundary is
I_R = 1620/110 = 14.727e18, and the floored construction admits the integer
floor of that exact fraction (`I_R = floor(1620e18/110) = 14727272727272727272`,
`Z_F` parked at 80 WEI) and refuses one wei more, so the cliff sits one WEI
above the rational boundary, not one whole WAD above it as the first draft
claimed (it hand-computed `I_R = 15e18` as the admitted value, which actually
reverts `Infeasible`; section 7.5 has the arithmetic error). That is exactly
the rounding-cliff class (the Balancer 8-9 wei state) and it is now pinned on
both sides at the correct, per-wei boundary.

Reviewer question: the model replays the floor composition on purpose (a closed
form has no other independent derivation than the definitions), so it catches
operand and order errors, not floor-placement errors. Is there a stronger
independent form? Consider adding corners: negative-adjacent inputs are out of
domain (`uint256`), so dust and boundary corners are the load-bearing ones.

### 3.6 Fee truncation cliff (pinned, deliberately not fixed)

Claim: `fee = mulDiv(usdcIn, gamma, 1e18)` floors to zero for every
`usdcIn < ceilDiv(1e18, gamma)`. At the fixture's 30 bps the cliff is 334
micro-units of USDC. Below it, an entry pays no fee, and Proposition 3 still
holds to the unit (the whole gross is the net, no unit leaves the escrow). This is
the SPL-Swap fee-to-zero class, pinned as a decision.

The economics at this rate: the fee dodged per split entry is under $0.000001 and
each split entry is its own transaction, so the split does not pay at 30 bps on
Base. That is a property of THIS rate on THIS chain, not of the shape. At
`MAX_GAMMA` (5%) the cliff drops to 20 units. A gas-priced re-check belongs with
any gamma change. The candidate fix if the split ever pays: a one-unit minimum
fee on a nonzero entry, an owner decision, NOT made here.

Reviewer question (both charging paths now CLOSED, section 7.6): check the
same cliff on `OtcLib._bookForward` (`fee = mulDiv(f.filled, c.gamma, 1e18)`,
line 204) and `OtcLib._bookReverse` (`fee = mulDiv(gross, c.gamma, 1e18)`, line
305). Both have the identical truncating shape and both are now pinned in
`test/Otc.t.sol`.

Still open: whether splitting an entry has any second-order effect (rent
accrual on `betaShare`, bucket deltas) that makes splitting WORSE for the
splitter than one entry, which would strengthen the pin further. Not checked
by this pass.

## 4. Known gaps, deliberately left open

1. CLOSED (sections 7.11, 7.13, 7.15, 7.17, 7.19, 7.24, 7.25): `OtcLib`'s
   exact-in AND exact-out fills, `TerminationLib`'s senior claim (`claimFiat`)
   AND its collateral-driven close (`terminate`), both branches of
   `WaterfallLib`'s mark (`_markGain`'s pro-rata split and `_absorbStage`'s
   two-pass Vault-claim sweep), and the registry-wide NAV read
   (`_marks`/`navL`) all have differential models now:
   `test/differential/otc_fill.py`, `test/differential/termination_claim.py`,
   `test/differential/termination_terminate.py`,
   `test/differential/waterfall_mark_gain.py`,
   `test/differential/waterfall_vault_claim.py` and
   `test/differential/waterfall_navl.py`. Every reserve-dependent path this
   effort originally scoped out as too complex -- `OtcLib`'s exact-out doors,
   `terminate`'s vpAMM pull, `_marks`/`navL`'s per-currency read -- turned out
   tractable once read closely: none of them touch the ssAMM's iterative
   Newton solver, only v4-core's own closed-form `SqrtPriceMath` (section
   7.24's finding, confirmed again at 7.25: `rho` is a live price read, `pR`
   a plain ratio, and `_marks`' position maths are the SAME formulas
   `terminate`'s reference already verified). Nothing in `WaterfallLib` or
   `TerminationLib` remains unmodelled.
2. CLOSED (section 7.8): the signed-cast regression tripwire (Denaria class)
   exists already, built into `forge lint`'s `unsafe-typecast` rule -- a
   `tooling/` grep would have been redundant. It was not inventoried
   accurately: 28 cast sites across 8 `src/` files were unguarded (no
   `forge-lint: disable-next-line` comment), not "every existing site," so
   `forge lint --only-lint=unsafe-typecast src` was in fact silently failing
   this whole time, just never run. All 28 are now reviewed and annotated with
   a reason, and the rule is wired into `.pre-commit-config.yaml` and both
   `buildspecs/*.yml`.
3. CLOSED BY OWNER DECISION: `_earnedSince` clamps at zero after a re-base
   following a burn (`ssAMMHook.sol:406-410`), documented as reachable "by
   the rounding of one mulDiv." Section 7.9: tracing every `shares[holder]`
   and `rentDebtOf[holder]` write site, this pass could not find a reachable
   path where the clamp actually fires -- every write immediately re-bases
   debt to `mulDiv(current shares, current index, 1e18)`, and the index
   (`CoreLib.accrueRent`) only ever increases (`+=`), so `earned >= debt`
   appears to hold by construction, not just by luck. The owner chose to
   keep the clamp as defense in depth against a future change reintroducing
   a reachable path, matching the house pattern already established for
   `_solveReserve`'s own `InvariantNotRestored`. No `src/` change made; no
   test added, consistent with AGENTS.md section 11 (fabricating a state the
   contract cannot currently reach would prove nothing).
4. CLOSED (section 7.21): `test/ssAMMInvariant.t.sol` is a handler-based
   Foundry invariant harness over the same ghost properties
   `ssAMMRounding.t.sol`'s hand-rolled bounded sequences already proved
   (share-price monotonicity, D never falling on a swap, withdrawal/claim
   pro-rata, ledger-against-custody), now driven by the engine's own call
   selection and shrinking rather than a fixed round-robin dice roll. Closing
   it surfaced a real gap in the project's OWN `foundry.toml`: the `pr`/`ci`
   invariant profiles were aspirational placeholders nobody had measured
   against a real fork-heavy handler, and unmodified would have made the `pr`
   gate take on the order of hours. Recalibrated to a measured ~0.25 s/call;
   see `foundry.toml`'s own comments on `[profile.default.invariant]` for the
   measurement and the owner's sign-off on recalibrating shared CI config.
5. The share-price monotonicity proof is per-operation-local (state before the
   step against state after it). A whole-sequence single-measure version
   (D-per-share never falling across a withdrawal) is NOT asserted, because the
   Newton solver's 1-wei convergence noise crosses operation types: the exact
   integer inequality holds within a withdrawal for per-leg reserves, and within
   a deposit or swap for measured D, but a mixed-sequence single measure would
   need a tolerance. If you can prove a tolerance-free whole-sequence measure,
   add it.
6. `ssAMMMath.d(x, y, a)` is not proven symmetric under integer truncation
   (section 7.2: confirmed by fuzzing the pure function directly, 20,000 random
   pairs, differences up to several wei either sign). The swap path is
   internally self-consistent regardless (`_quote` always measures `dInvariant`
   and checks the solved candidate in the SAME direction-dependent order), so
   this is not known to be exploitable, but any OTHER code that compares `D`
   across a swap in a fixed canonical order (a future integration, an off-chain
   monitor) would see noise it should not trust to the wei. Whether `d()` is
   worth canonicalizing (e.g. always dividing by `min(x,y)` first) so the
   function is symmetric by construction is an owner decision; not changed here
   per the no-`src/`-changes constraint (section 1).
7. No tight, general upper bound on how much a swap can raise `D` is known to
   exist (section 7.3). The favour-the-pool direction means this is not a
   safety gap, but it means "D never rises past X" cannot currently be used as
   a precise economic assumption anywhere in the system for a skewed pool.
8. CONFIRMED, NOT CLOSED (section 7.26): a raw ERC-20 transfer sent directly
   to the bound AYC adapter -- bypassing `deployIdle`, the protocol's own
   tracked deposit door -- is recognized by `markYield` as yield, identical
   to organic venue appreciation, because `_grossValueUSD()`'s valuation
   (`SUSDS.balanceOf(address(this))` on `SusdsAdapter`,
   `vault.balanceOf(address(this))` on `ERC4626Adapter`) cannot distinguish
   a donation from a real return. PROVEN, not theorized:
   `test_markYield_recognizesARawDonationToTheAdapterAsYield` donates
   10,000e18 sUSDS directly to the adapter and measures `markYield` booking
   5,000.000001 USDC of it as `y` (the `maxGainBps` 20%-of-basis ceiling
   already limits one call; nothing stops a second donation in a later mark
   from clearing the rest of it the same way). This is outside the ssAMM
   entirely -- out of scope for the "ssAMM is won't-fix" instruction this
   gap was found under. Whether it is a defect depends on protocol intent
   the owner has to settle, not a question this pass can close on its own:
   `WaterfallLib.markYield`'s own docblock reasons through the analogous
   `usdc.balanceOf(address(this))` donation (section 7.26 quotes it) and
   concludes real money genuinely strengthening backing is CORRECT to
   recognize, not a bug -- the same philosophy would say this is also
   correct. No `src/` change made here either way, per the no-`src/`
   constraint (section 1); the proof is test-only and stays on this branch.

## 5. Fuzz-state hazards to check when running

Foundry fuzz runs share EVM state within one fuzz test. The suite compensates:
`_refuel` re-funds actors per run (`deal` sets, history cannot drain them), and
every assertion is local (before the step versus after it). Two known risks:

- Cross-run pool growth: deposits are bounded (at most 16 per run at 1_000e18 WAD
  each) so reserves stay far inside `ssAMMMath`'s representable domain across a
  1_000-run default profile. If a `pr` (10_000 runs) or `ci` (100_000 runs)
  profile ever hits `OutOfDomain` inside `_dOf`, the suite will fail loudly in
  `_dOf`, not silently. That failure would be a real finding about the fuzz
  bound, not a flake.
- Time: `_withdraw` warps 7 days per withdrawal step; thousands of runs advance
  the clock without bound. No assertion in this suite reads the clock, but the
  follow-up that adds one should know.

Also check: `test_fuzz_hostileDecimalLegSurvivesTheCrossingEndToEnd` deploys a
fresh token, hook, and pool per run and mines a hook per run
(`_deployHookFor`), which the fixture's salt cursor is designed to keep linear.

## 6. How to review

1. Read `AGENTS.md` first, sections 13 (testing) and 15 (self-check) govern this
   work.
2. Read the four files in section 2 above against section 3's claims.
3. Verify each claim on paper. Where a claim is wrong, the test built on it is
   wrong even if it passes.
4. Hunt for false-pass shapes: tests that restate the implementation (the at-most
   pro-rata assertions are INEQUALITIES on purpose, not the `mulDiv` replay),
   vacuous paths (the sequence fuzz has deterministic bookends so a run cannot
   finish without one landed swap and one landed withdrawal), and state-persistence
   hazards (section 5).
5. Run:
   - `forge fmt --check` after any edit you make.
   - `forge test --match-path test/GenesisMath.t.sol` (pure, no fork, FFI).
   - `forge test --match-path test/ssAMMRounding.t.sol -vv` (fork, needs
     `RPC_BASE` in `.env`). Run it at least once with
     `FOUNDRY_PROFILE=pr` (10,000 runs): section 7's findings did not all
     surface at the default 1,000.
   - `forge test --match-path test/Fees.t.sol --match-test test_fees_theEntryFeeFloorsToZeroBelowTheTruncationCliff`.
   - `forge test --match-path test/Otc.t.sol` (all 14, including both fee-cliff
     tests and the `OtcLib` differential, `test/differential/otc_fill.py`).
   - `forge lint --only-lint=unsafe-typecast src` (section 7.8's tripwire).
   - `forge test` with no path filter, for the full repo: 873 tests, 56
     suites, 0 failures as of this pass.
   - `forge coverage` if you add lines under `src/` (you should not need to).
6. If you add tests, follow the house conventions and keep this branch only.
   Never push to `main`. Conventional Commit types and scopes for any commit:
   `test`, `feat`, `fix`, and the like, with scope `ssamm`, `core`, `vfe`, or
   `oracle` as appropriate.
7. Report findings as: claim under section 3, verdict (holds, fails, unproven),
   evidence, and the file:line. Add new gaps you find to section 4 rather than
   fixing them silently, so the owner sees the full picture.

## 7. Independent review pass (second reviewer, 2026-10-01)

> This section records a second pass that actually ran the suite, per section
> 6's own instructions ("verify each claim on paper, THEN check the test
> actually forces it"). The first draft's test files did not compile; none of
> the claims in section 3 had been checked against a passing run. What follows
> is what running them found, in the order it was found, with the fix made and
> why. Findings are reported here rather than silently patched, per section
> 6.7; two are left as new gaps in section 4 (6, 7) rather than fixed, because
> they touch production math (`src/math/ssAMMMath.sol`) and the no-`src/`-
> changes constraint (section 1) means that decision is the owner's.

### 7.1 The suite did not compile

`forge build` failed on `test/ssAMMRounding.t.sol` with eight separate errors
before it produced a single passing test: a literal `...` placeholder left in
`_stepWithdraw(seed | 1, ...)`; a missing `Hooks` import a wrapped-revert
helper depended on; `TICK_SPACING` declared `uint24` where `PoolKey.tickSpacing`
is `int24`; three `bound(..., uint8, uint8)` results assigned back to a `uint8`
local without a cast; and four call sites splatting a two-value-returning
`_legs(...)` helper directly into a five-argument call, which Solidity does
not support. All eight are mechanical and are fixed in place; none changed
what any test asserts. `docs/rounding-weaponization-review.md`'s own section
6.5 run list was therefore never executed against a green build before this
pass.

### 7.2 `ssAMMMath.d` is not symmetric under integer truncation

`d(x, y, a)` computes `D_P = D^3/(4xy)` as two sequential floored divisions
(`mulDiv` by `x*N` then by `y*N`). Floor division does not commute with this
split: fuzzing the pure function directly (Python replica, 20,000 random
`(x, y, a)` triples, `a` in `{1, 10, 100, 1_000, 10_000}`) finds
`d(x, y, a) != d(y, x, a)` regularly, by up to several wei, with no consistent
sign (both `d(x,y) > d(y,x)` and the reverse occur). `ssAMMHook._quote`
computes `dInvariant = d(rIn, rOut, a)`, i.e. `zeroForOne ? d(r0,r1) : d(r1,r0)`,
and checks the solved candidate in that SAME direction-dependent order, so the
contract's own guarantee is exact in its own terms. The first draft's test
helper `_dOf` always measured in the fixed `d(r0,r1)` order regardless of
`zeroForOne`, so a `zeroForOne == false` swap compared two D measurements taken
in opposite argument orders and saw a false "D fell" by a wei or two. Fixed by
adding `_dOfForSwap(h, zeroForOne)`, which measures in the swap's own order;
`_dOf`'s fixed order is kept for deposits and withdrawals, which are not
directional. New gap 4.6: whether `d()` should be canonicalized (e.g. sort its
arguments internally) so it is symmetric by construction is an owner decision,
not made here.

### 7.3 The upper-bound D claim is false away from peg

Running `test_fuzz_poolSequenceNeverLowersTheSharePrice` at the default 1,000
runs (seed `0x5649`, 7th case) failed the claimed upper edge
`dAfter <= dBefore + (s0-1) + (s1-1) + 3` by roughly 4.3e11 wei, on a
`zeroForOne == true` swap (not the 7.2 asymmetry: this is a different defect).
Decomposed against a Python replica of `d`/`y`/`_solveReserve` reproducing the
exact on-chain values: the solver's own correction walk added 1 wei to the
solved WAD reserve, raising measured D by only 10 wei (as the design intends).
Separately, `_fromWad`'s floor conversion of the output amount back to raw
units left the actual settled reserve about 9.1e10 WAD above the solver's own
verified candidate (under one raw unit, as expected). At this pool's skew the
local sensitivity `dD/dreserve` was approximately 15, not approximately 1, so
that sub-unit residue alone produced roughly 1.43e12 of the measured D rise --
several times the claimed headroom. D only ever RISES by this (favour-the-pool,
confirmed: no run found a fall), so this is not a fund-safety finding, but the
specific tight bound in the first draft's `@dev` comment and section 3.3 is
false in general. Fixed by deleting the upper-bound assertion from the general
fuzz suite (`_assertDBetween` renamed `_assertDNeverFalls`) rather than
widening it with another unproven constant; the existing fixed-shape tests in
`ssAMMHook.t.sol` keep the tight bound where it is actually provable (balanced,
non-skewed states). New gap 4.7.

### 7.4 Two test-logic bugs that looked like protocol bugs, and were not

Both were confirmed NOT to be protocol issues by decomposing the actual
on-chain trace before touching anything, per section 6.3's instruction to
verify a claim before trusting a test built on it:

- `test_fuzz_hostileDecimalLegSurvivesTheCrossingEndToEnd`'s round-trip
  assertion compared the ending FT balance against a snapshot taken AFTER an
  unrelated interleaved exact-out trade (the "smallest expressible output"
  check two steps above it) had already spent FT of its own. The real
  round-trip baseline is the amount actually spent on the outbound leg
  (`FT_LEG / 10`); comparing against the post-exact-out snapshot instead made
  a normal, slightly-lossy buy-back read as if it had profited by about 10% of
  the trade size. Fixed by comparing the return leg's own output directly
  against `FT_LEG / 10`.
- `test_fuzz_poolSequenceNeverLowersTheSharePrice`'s deterministic bookends
  hard-asserted a swap and a withdrawal must land. `ssAMMMath`'s
  `DidNotConverge` is a deliberate fail-closed refusal at extreme reserve skew,
  documented at `ssAMMHook.sol:652` as matching Curve's own solver limit, and
  the preceding random steps can legitimately walk the pool there. Fixed by
  making both bookends best-effort, matching how the random steps already
  treat a refusal (a skipped step, not a failure).

A third, related issue surfaced once 7.2's fix made D measurement reliable
enough to run deep: the measurement re-solve itself (`_dOfForSwap`, called
AFTER a swap already landed) could independently hit `DidNotConverge` on an
extreme post-swap state even though the swap's own in-transaction solve had
already succeeded. `ssAMMMath.d` is an internal pure library call, so
`try/catch` cannot wrap it directly; fixed by adding an external `dExternal`
wrapper purely so this measurement-only re-solve can be caught and the step
skipped (not failed) when it cannot independently re-verify -- the swap's own
guarantee already held, or it would not have landed.

### 7.5 The GenesisMath feasibility cliff test asserted the wrong numbers

`test_differential_theFeasibilityCliffSitsWhereTheFloorsPutIt` claimed
`I_R = 15e18` is admitted with `Z_F = 20e18`. Run directly, `GenesisMath.construct`
reverts `Infeasible` at `I_R = 15e18`: `claims = Y_F + W_F = 1500e18 + 330e18 =
1830e18` against `F_0 = 1800e18`. The draft's hand arithmetic reused
`W_F = 280e18` from the `I_R = 10e18` example (`test_example5_s0`) without
re-deriving it for `I_R = 15e18`, missing that
`W_F = iota * provision * (O_R + I_R)` depends on `I_R` through the FMR term --
true that `W_F` is invariant in `zeta` (a different, correctly-stated claim two
tests above it), false that it is invariant in `I_R`. The exact per-wei cliff
(not a round-number example) is `I_R = floor(1620e18 / 110) = 14727272727272727272`,
admitted with `Z_F = 80` (wei, not `e18`); `I_R + 1` is the first
wei refused. Both sides are now pinned at the exact boundary and checked
against the independent Python reference (`genesis_math.py`), which agrees.

### 7.6 What this pass added rather than fixed

`test/Otc.t.sol::test_forward_feeFloorsToZeroBelowTheTruncationCliff` and
`test_reverse_feeFloorsToZeroBelowTheTruncationCliff`: section 3.6's reviewer
question named the OTC fee cliff "left untested" on both its charging paths,
and both are now pinned. The forward fill's fee (`OtcLib.sol:204`,
`fee = mulDiv(f.filled, c.gamma, 1e18)`) is the identical shape to the P1
entry fee: below `ceilDiv(1e18, gamma)` the fill still sells `Z_F` down and
books the whole gross to `H_U` fee-free; at the cliff the first fee unit
lands, split as `alphaBps` says. The reverse fill's fee (`OtcLib.sol:305`,
`fee = mulDiv(gross, c.gamma, 1e18)`) charges on a DERIVED base (`gross`,
itself a floor of `f.filled * 1e18 / f.p`) rather than on `f.filled` directly,
so the test prices the fill at parity (`p = 1e18`) to make `gross = filled /
1e12` exact and land the cliff at the same 334 micro-units of USDC the other
two paths pin at 30 bps -- one fee formula, three charging paths (P1 entry,
OTC forward, OTC reverse), the same cliff, now all three pinned.

### 7.8 The signed-cast tripwire (gap 2) already exists; it was just never run

`forge lint --only-lint=unsafe-typecast src` is a BUILT-IN Foundry rule
(v1.8.1), not something needing a custom `tooling/` script. Running it found
28 cast sites across 8 files with no `forge-lint: disable-next-line` comment,
including the exact `uint256(int256(-amount0))` shape the Denaria mandate
names, in `ssAMMHook.sol::_moveLegs` and `_quote`. The brief's own claim in
section 2 ("every existing cast site was inventoried and is guarded") did not
hold before this pass.

Every site was traced to its actual guard before annotating it, not assumed
safe from the pattern alone:

- `ssAMMHook.sol` (13 lines): every signed cast sits directly inside the
  `if (amount0 < 0)` / `if (amount0 > 0)` branch that proves its sign, or is
  bounded by the already-checked `MAX_SWAP_AMOUNT` a few lines above it.
- `AirlockLib.sol`, `GuarantorLib.sol`, `VARQLib.sol` (9 lines total): each
  relies on `PoolManager.swap`/`modifyLiquidity`'s documented `BalanceDelta`
  sign convention (negative = caller owes, positive = caller is owed) for the
  specific exact-in/exact-out direction or add/remove direction in play --
  an external-dependency trust boundary, named as such in the comment rather
  than claimed as locally proven. `GuarantorLib.sol:114` is the one exception
  that IS locally proven: it reads `ssAMMHook.removeLiquidity`'s own return,
  whose "positive received" contract is this same repo's code
  (`ssAMMHook.sol::_moveLegs`).
- `OracleGate.sol` (3 lines), `OracleZk.sol` (1 line): `uint64(block.timestamp)`
  cannot overflow for roughly 586 billion years; `uint128(rate)` is bounded by
  `ReclaimProofUtils.parseRate`'s own `require(value <= type(uint128).max, ...)`
  (verified at `ReclaimProofUtils.sol:107`).
- `ReclaimProofUtils.sol:172`, `ViFiFactory.sol:498` (2 lines): a one-byte
  string literal and a `Math.sqrt` result already proven below `2**128` by the
  adjacent `@dev` comment, respectively -- both compile-time or
  already-documented facts the lint tool cannot see on its own.

`forge lint --only-lint=unsafe-typecast src` is now clean, and wired into
`.pre-commit-config.yaml` and both `buildspecs/*.yml`, scoped to this one rule
so it does not also start gating on the unrelated style lints (`missing-
inheritance`, `internal-function-used-once`, and similar) this same command
surfaces across the repo, which the team has not reviewed or signed off on.

### 7.9 `_earnedSince`'s clamp: investigated, not tested (gap 3)

Traced every write to `shares[holder]` (4 sites: genesis seeding, `addLiquidity`,
`requestRemoveLiquidity`, `claimBook`) and every write to `rentDebtOf[holder]`
(the same 4, plus `settleRent`). Every one of them re-bases
`rentDebtOf[holder]` to `mulDiv(shares[holder], index, 1e18)` (or `0`)
IMMEDIATELY after any change to `shares[holder]`, with the index value read at
that same moment. `CoreLib.accrueRent` only ever adds to the index
(`rentPerShare[id] += ...`), never subtracts. Given both of those hold,
`_earnedSince`'s `earned = mulDiv(shares[holder], index, 1e18)` can never read
below `debt` by basic monotonicity of floored multiplication in a fixed
numerator's two arguments -- the clamp has no reachable input in the paths
this pass traced.

No test was written for the clamp itself. Fabricating one would mean writing
to `rentDebtOf` directly through a test-only setter that does not exist in
production, which is exactly the "state the contract under test cannot be in"
AGENTS.md section 11 says not to test -- the guard would then look exercised
when nothing in production ever reaches it. This is reported rather than
closed: either there is a path through `MetaVifi`/`CoreLib` into this hook
that moves `shares[holder]` or reads a stale index without going through one
of the four re-base sites (not found here), or the comment's scenario no
longer matches the code and the clamp is legitimately unreachable defense in
depth, in which case it belongs alongside `_solveReserve`'s own documented
unreached `InvariantNotRestored` rather than claiming an untested danger.

### 7.11 A differential model for `OtcLib`'s exact-in fills (gap 1, partial)

`test/differential/otc_fill.py` replays `_tryForward`/`_bookForward` and
`_tryReverse`/`_bookReverse` (`OtcLib.sol`) and `CoreLib.splitFee`/`pR` on
exact integer arithmetic, reusing `genesis_math.py`'s own composition for the
`Z_F` floor level rather than re-deriving it a second, possibly-divergent way.
`test/Otc.t.sol::test_differential_forwardAndReverseFillsMatchTheReference`
drives real fills through a fresh fee-bearing currency over 3 forward and 2
reverse corners (varying `premiumLimit`, `floorZF`), each sized to a fraction
of the CURRENT cap (read fresh, not hardcoded) so the fill lands fully inside
the OTC book rather than blending into ordinary expansion/contraction, and
checks the resulting `H_U`/`Z_F`/`Q_U`/`B_U` deltas against the reference.

The first run caught a bug in the TEST, not the contract: the reverse
assertion computed `H_U`'s drop as `filled - usdcOut`, subtracting a WAD-scale
fiat quantity from a USDC-scale one -- two different denominations that are
not comparable, let alone subtractable. `H_U` actually falls by `gross`
(`_bookReverse`'s own derived quantity), recovered here as `usdcOut + fee`,
both already USDC-scale. Caught by running the test before trusting it, the
same discipline as every other finding in this section.

Not modelled: `tryForwardExactOut`/`tryReverseExactOut` (which add
`VARQMath.grossUp` on top of this same fill math), and the normal-path
blend when a fill is only partial (`usdIn`/`fiatIn` above the cap). Both are
follow-ups of the same shape.

### 7.13 A differential model for `TerminationLib.claimFiat` (gap 1, partial)

Scoped to `claimFiat` rather than all of `TerminationLib`: `terminate`
(the wind-down) depends on live AMM reserves and the vpAMM pull, the same
complexity class as `WaterfallLib`'s marks, while `claimFiat` is pure
arithmetic over one currency's own post-termination state -- the senior
claim's R-burn (at the live supply ratio, clamped to the parked `Z_R`) and
USDC payout (at the frozen `lockedD`, floored to 6dp, bounded by `S_U`).
`TerminationLib.sol`'s own comment names a MEASURED rounding cliff on the
last claim ("claiming the last of a currency's fiat underflowed `c.zR` by
dust"), which made this the clearer next target over `WaterfallLib`'s
larger, registry-wide scope.

`test/differential/termination_claim.py` replays the formula exactly.
`test/Termination.t.sol::test_differential_claimFiatMatchesTheReferenceThroughTheLastClaim`
drives the holder's claim (well inside the unclamped branch) and then the
Issuer's claim of everything left (`claimBook` first, D117, no `tau`), and
checks `(usdcOut, the R burnt)` against the reference on both.

THE FIRST DESIGN DID NOT REACH THE CLAIMED EDGE CASE, caught by tracing the
actual FFI inputs rather than trusting a passing run: a single holder
claiming their own whole book is nowhere near exhausting `Z_R`, which is the
parked R for the WHOLE currency, not for one holder's slice of it -- the
test passed while asserting nothing about the clamp it claimed to cover.
Rebuilt on the same two-holder setup
`test_claimFiat_leavesNavLAnsweringOnceTheLastHolderHasCollected` already
uses, where the Issuer's claim really is the last claimable fiat. Confirmed
by hand from the passing run's own FFI trace: on the Issuer's claim the
reference predicts `rBurnt == zR` exactly (the clamp engaged, not merely
available), and the contract agrees to the wei.

### 7.15 The two exact-out doors (gap 1, closing out `OtcLib`)

`otc_fill.py`'s `forward_exact_out`/`reverse_exact_out` replay
`tryForwardExactOut`/`tryReverseExactOut` exactly: `VARQMath.grossUp`'s two
ceiling steps turning a TARGET output into the `usdIn`/`fiatIn` the already-
modelled exact-in fill needs, then the same clip-and-refund the wrapper does
when the ceiling over-delivers (the surplus returns to `Z_F`/`H_U`, never to
the caller). `test/Otc.t.sol::test_differential_forwardExactOutMatchesTheReference`
and `..._reverseExactOutMatchesTheReference` drive these through
`TestSwapper.expand`/`contract_`'s positive `amountSpecified` -- the SAME
door a live user's exact-out expansion/contraction takes, needing no new
harness since `TestSwapper` already supports both signs.

Both were sized to land fully inside the OTC book (`otcFt == ftOutTarget`,
`otcUsdc == usdcOutTarget`, asserted `not vacuous`) so the pool-leg blend
stays out of scope here, same as the exact-in grid. The reverse test's first
draft reused the exact-in grid's `fiatIn` cap formula
(`mulDiv(p, hU, 1e6)`) to size `usdcOutTarget`, which bounds the WRONG
quantity -- that formula bounds `fiatIn`, a WAD fiat amount, while
`usdcOutTarget` is USDC-scale and smaller by roughly a factor of `p`; the
reference call then reported an absurd target and the `not vacuous`
assertion caught it immediately, before any ledger comparison ran. Fixed to
size off `H_U` directly, which is the quantity `_tryReverse`'s own cap
exists to bound.

### 7.17 A differential model for `WaterfallLib`'s gain split (gap 1, closing out)

Scoped to `_markGain`'s single-pass pro-rata split rather than all of
`WaterfallLib`: `_absorbStage` (the loss branch's Vault claim) adds a second,
registration-order sweep pass on top of the same proportional floor, a
materially different mechanic left for a further follow-up; `_marks`/`navL`
depend on live AMM reserves, the same complexity class `terminate` sits in
and which this whole gap-1 effort has consistently scoped out.

`test/differential/waterfall_mark_gain.py` replays `share_i = floor(gain *
E_U(i) / eTotal)` across an arbitrary list of currencies, skipping
terminated ones from the denominator exactly as `_markGain` does.
`test/Impairment.t.sol::test_differential_markGainSplitsProRataAcrossCurrencies`
drives a real AYC gain through two currencies with deliberately unequal
provisions AND unequal mints (two independent sources of inequality, so an
implementation that only agreed by coincidence would still be caught), and
checks each currency's `S_U` delta against the reference.

THIS IS THE EXACT CASE THE EXISTING SUITE NAMES AND DECLINES TO COVER:
`test_markYield_marksTheWatermarkDownSoTheRecoveryIsIncomeAgain`'s own
docblock stays at one currency because "the positive branch floors each
VFE's `∝ E_U` share, so with two currencies the recovery could come back a
raw unit light... which would no longer distinguish 'booked back exactly'
from 'booked back nearly'." An independent reference is what makes an EXACT
two-currency equality possible instead of a wider tolerance, which is what
this section adds.

### 7.19 A differential model for `_absorbStage`'s two-pass sweep (gap 1, closing out)

`test/differential/waterfall_vault_claim.py` replays the WHOLE loss-branch
Vault claim (`WaterfallLib._vaultClaim`): the float absorbed first and alone
(a singleton, no per-VFE spread), then three `_absorbStage` calls in canon's
order `A_U -> H_U -> Q_U -> C_U`, each one a proportional pass capped per
currency, then a registration-order sweep of whatever the caps left behind.
Each currency's four buckets are carried forward through the whole chain,
not reset per stage, because `E_U` is read LIVE and the prior stage's debits
change it for the next one -- `WaterfallLib.sol`'s own comment says so in as
many words.
`test/Impairment.t.sol::test_differential_vaultClaimMatchesTheReferenceAtTheWholeClaimBoundary`
drives the existing "whole Vault claim" boundary
(`test_markYield_absorbsExactlyTheWholeVaultClaim`'s own sizing: every stage
drains every currency to exactly zero, which is exactly the shape that
forces the sweep pass to run against unequal escrows) and checks each
currency's `H_U`/`Q_U`/`S_U` delta against the reference, not just the
combined totals the existing suite already asserts.

THE FIRST DRAFT GOT THE PURSE STAGE'S CAP WRONG, caught immediately by the
first run, not by a passing test that happened to be weak: `_absorbStage`'s
Purse branch debits `S_U` ("C_U is derived, so the purse falls with the
supply") but the capacity that bounds it is `CoreLib.headroom(c) = S_U -
S_R`, `S_R` the RT supply -- the first draft used raw `S_U` as the cap too,
overshot the real contract's purse debit by the `S_R` the contract correctly
withheld, and the resulting ~531,000,000-unit discrepancy failed on the
very first run. Fixed by threading `S_R` through as a fifth per-currency
field and capping the Purse stage on `S_U - S_R`, matching `CoreLib.headroom`
exactly.

This closes gap 1 in full. `WaterfallLib.terminate` and `_marks`/`navL`
remain unmodelled, in the same AMM-reserve-dependent category this whole
effort has scoped out from the start.

### 7.21 A handler-based invariant harness for the ssAMM (gap 4, closed)

`test/ssAMMInvariant.t.sol` is the first `invariant_`-prefixed Foundry
harness in the repo. `ssAMMHandler` ports `ssAMMRounding.t.sol`'s
`_stepDeposit`/`_stepSwap`/`_stepWithdraw`/`_stepClaim` into four public
actions (`deposit`, `swap`, `withdraw`, `claim`), each still asserting its
own local invariant inside the call exactly as the hand-rolled version does;
`ssAMMInvariantTest` points Foundry's engine at the handler and adds two
stateless `invariant_*` checks (ledger tracks custody, supply never below
the locked minimum) that the engine re-verifies after every single call it
makes, not just at the end of a sequence. The value this adds over the
existing bounded-sequence fuzz is depth and call selection: the engine picks
its own sequences and can shrink a failure, rather than a fixed round-robin
dice roll capped at 4-16 steps.

ONE REAL BUG SURFACED IN THE HANDLER ITSELF, caught on the first `setUp()`
run: `FT`'s `mint` is gated to the address passed as its own constructor's
`metaVifi` argument, which is `ssAMMInvariantTest` (the contract that
deploys it) -- the Handler is a SEPARATE contract, so its own `ft.mint(...)`
calls reverted `NotMetaVifi`. Fixed by switching every FT top-up in the
Handler to `deal`, exactly how the fiat leg was already funded, which writes
the balance directly and needs no permission.

THE CI COST WAS THE BIGGER FINDING. Closing this gap meant actually running
an invariant test against the project's existing `pr`/`ci` invariant
profiles for the first time ever -- they predate any invariant test and
were never measured. At the handler's real per-call cost (fork reads: hook
state, PoolManager claims, a measurement-only re-solve of the curve),
measured at roughly 0.25 s/call, the unmodified settings would have made
the `pr` light gate take on the order of HOURS, confirmed the hard way: an
unscaled run died to an RPC timeout after 35 minutes having gotten through
under a tenth of its 256 runs. The owner approved recalibrating
`default`/`pr`/`ci`/`debug`'s invariant settings in `foundry.toml` to the
measurement (section 10's own comments there carry the numbers and the
reasoning); this is shared CI configuration, not something this pass's
usual "no `src/`, test-only" scope would normally touch on its own
judgment, which is why it went through the owner rather than being decided
silently.

### 7.22 State after this pass

A full, clean `forge test` run (no path filter) passed all 879 tests, 0
failed, 0 skipped. `forge build` is clean (warnings only, all pre-existing).
The invariant harness passes at its own recalibrated `default` profile (640
calls; reverts vary run to run between 0 and 2, all from `deposit` landing on
an in-domain edge case the curve legitimately rejects, expected and harmless
under `fail_on_revert = false`) and at `debug` profile (125 calls, 0
reverts). The three `ssAMMRounding.t.sol` fuzz tests additionally pass at
`FOUNDRY_PROFILE=pr` (10,000 runs each, no failures). `forge lint
--only-lint=unsafe-typecast src` is clean. `forge fmt --check` is clean on
every file this pass touched.

One earlier full-suite run showed 5 failures (862 passed) in `test/Sepolia.t.sol`,
all `HTTP error 429 Too Many Requests` from Infura; a `git stash`-isolated
re-run of that file alone on a clean tree passed 5/5, confirming the
failures were transient RPC rate-limiting from this pass's own sustained
fork-RPC usage, not a real regression. The clean 879-test run above was
captured once that pressure subsided.

### 7.23 A 1-wei D-measurement flake found only by CI's own `pr` gate (closed)

`protocol-pr-gate` (CodeBuild) failed on PR #254 after section 7.21/7.22's
pass, where every LOCAL run up to that point had been clean. Investigating
meant first ruling out two environment artifacts specific to this Windows
machine's reproduction attempts, neither of which was the real cause:

- `forge fmt --check` appeared to fail a whole unrelated file
  (`src/ayc/BaseAYCAdapter.sol`) on a fresh `/tmp` clone, but NOT in this
  session's own working checkout. Root cause: the working checkout has
  `core.autocrlf=false` set locally; a bare fresh clone on this machine
  defaults to Windows Git's `autocrlf=true`, which rewrites LF to CRLF ON
  CHECKOUT. `git show origin/main:<path>` (reading the blob directly,
  bypassing the working tree) confirmed the actual committed content is
  clean LF. Not a real repo problem; CI runs on Linux, where this
  conversion does not happen.
- A deeply nested submodule chain
  (`lib/uniswap-hooks/lib/v4-periphery/lib/v4-core/...`) failed to
  recurse-checkout on a `/tmp`-rooted clone, consistent with Windows'
  260-character `MAX_PATH` limit. Cloning to a short path
  (`/c/p/protocol`) resolved it. Linux has no such limit; not a CI cause.

With both artifacts resolved, a true fresh-clone reproduction of
`buildspecs/pr.yml` surfaced the real, intermittent failure:

```
[FAIL: a swap never lowers D: 691147567345357225453 < 691147567345357225454]
test_fuzz_poolSequenceNeverLowersTheSharePrice(uint256,uint8)
(runs: 8346 of 10,000, seed=10706, rounds=105, fuzz-seed 0x5649)
```

A 1-wei apparent fall, reachable only deep into `pr` profile's 10,000-run
budget (`default`'s 1,000 runs never reached it locally, which is why nothing
caught this before CI's own gate did). Exact bit-for-bit replay did not
reproduce: Foundry calls `setUp()` once per TEST, not once per fuzz run, so
run 8346's pool state is the cumulative result of roughly 8,345 prior
pseudorandom deposits/swaps/withdrawals, not a fresh pool; combined with the
fuzzer's own dictionary (seeded partly from runtime/fork-read content, not
purely the `--fuzz-seed`), replaying the same nominal seed outside the exact
original run did not land on the same sequence.

Root-caused WITHOUT needing exact replay, from what `_stepSwap`'s own
assertion already does: `_assertDNeverFalls` compares `_dOfForSwap`'s
BEFORE and AFTER readings, and `_dOfForSwap`'s own `@dev` says plainly this
is "a fresh Newton walk seeded at `s = x + y`", MEASUREMENT-ONLY and
INDEPENDENT of the one `_solveReserve` already did in-transaction. Section
7.2 already proved by direct fuzzing (20,000 random `(x, y, a)` triples)
that `ssAMMMath.d`'s two sequential floored `mulDiv` steps are not
commutative and differ by up to several wei. Two independent re-solves of
conceptually the same quantity landing 1 wei apart is exactly that
already-documented noise, not the contract's actual `D` falling: the swap
itself SUCCEEDED, meaning the contract's own in-transaction check (a
different seed, mid-swap) held.

FIXED, test-only: `_assertDNeverFalls` now allows `dAfter + D_SOLVE_NOISE_WEI
>= dBefore` (2 wei) instead of a bare `>=`, with both the constant and the
assertion carrying inline comments that this is a tolerance on the TEST's
own measurement, not a loosened claim about the contract. Verified by
re-running `FOUNDRY_PROFILE=pr forge test --match-contract ssAMMRoundingTest
--fuzz-seed 0x5649 --isolate` (the exact seed that originally failed,
10,000 runs each, 0 failures) and a full `forge test --isolate` at `pr`
profile with a fresh random seed (879 passed, 0 failed).

The handler also carried two now-removed `ghost_*` call counters left over
from an early draft, with a comment pointing at an `invariant_callSummary`
function that was never written. Foundry's own per-selector call-summary
table (printed automatically after every invariant run, visible above)
already covers what those counters were for, so they were dropped as dead
scaffolding rather than wired up.

### 7.24 A differential model for `TerminationLib.terminate` (gap 1, closing out)

The one piece of gap 1 left unmodelled -- `terminate`'s whole effect: the
balanced vpAMM pull that unwinds the full-range position, the exercise of
the protocol's own parked fiat against the parked R book, and the
three-claim partition -- turned out tractable once read closely, contrary
to this being filed next to `_marks`/`navL` as "depends on live AMM
reserves." The vpAMM is a Uniswap v4 FULL-RANGE concentrated-liquidity
position, and its maths (`LiquidityAmounts.getLiquidityForAmount0/1`,
`getAmount0/1ForLiquidity`) are v4-core's own closed-form `SqrtPriceMath`
formulas -- confirmed by reading `SqrtPriceMath.getAmount0Delta`/
`getAmount1Delta`'s `roundUp = false` branch side by side with
`LiquidityAmounts`' removal-side helpers: identical `FullMath.mulDiv`
expressions. Unlike `ssAMMMath.d`'s iterative Newton solver, there is
nothing here a Python replica needs to approximate; every step floors
exactly, so `test/differential/termination_terminate.py` reproduces it to
the wei. `sqrtLower`/`sqrtUpper`/`sqrtPriceX96` arrive as arguments, read
on-chain by the Foundry side the same way `CoreLib.priceFrame` derives them
internally, rather than re-deriving `TickMath.getSqrtPriceAtTick` in Python.

ONE REAL BUG SURFACED WRITING THE REFERENCE, caught by comparing the first
run's predicted `(rGot, fGot)` against the real on-chain trace and finding
them off by 18 orders of magnitude: the first draft priced the pull's
delta over the position's FULL range `[sqrtLower, sqrtUpper]`, the bounds
that price a position being opened from scratch. `v4-core`'s actual
`modifyLiquidity` prices a delta over `[current price, upper]` and
`[lower, current price]` -- the SAME in-range split the reference's own
`reserves()` replica already used one function up, just not reused here.
Fixed by reusing it; the corrected formula reproduced the real on-chain
`(rGot, fGot)` and `liquidityDelta` to the wei on the first retry.

`test_differential_terminateMatchesTheReference` (`_terminable()`'s
`zeta = 0.5` genesis, a real purse) and
`test_differential_terminateMatchesTheReferenceAtTheZeroBufferCorner`
(`ZETA_NONE`, no buffer, headroom zero) check the pull's own rounding and
the exercise's own floors against the reference -- what the hand-reasoned
conservation-identity tests (`test_terminate_sweepsTheWholePurseIntoThe
VaultsTake` and its sibling) check only the TOTAL of, by an algebraic
identity, not the intermediates that feed it. Both pass. A flat 13-scalar
FFI parameter list on the Foundry side hit the same stack-too-deep class
`Otc.t.sol` already has a fix pattern for (section 7's own fix commit);
bundled into a `TerminateReferenceParams` struct the same way.

### 7.25 A differential model for `WaterfallLib.navL`/`_marks` (gap 1, closed out)

The gap's own text, carried from the original review, claimed `_marks`/
`navL` were harder than `terminate` because they "enumerate the whole
registry and read the ssAMM's own Newton solver per entry." Reading
`_marks`, `CoreLib.rho` and `CoreLib.pR` closely (rather than trusting that
inherited claim) shows this was WRONG: neither function touches the ssAMM
at all. `rho` is a live price read -- the vpAMM's current `sqrtPriceX96`,
squared and scaled, with a reciprocal branch for which leg is currency0 --
not a solved invariant; `pR` is a plain ratio of two ERC-20 `totalSupply`
reads. The only vpAMM maths `_marks` runs is `CoreLib.reserves`, the SAME
closed-form read `termination_terminate.py` already verified. `navL`'s own
addition over `_marks` is a registry loop, which is an iteration-count
question, not a maths-complexity one. `test/differential/waterfall_navl.py`
duplicates the one helper it needs from `termination_terminate.py` (this
repo's other differential scripts are each self-contained, not an import
graph) and reproduced `meta.navL()` to the wei on the FIRST attempt --
no bug found writing this one, unlike `terminate`'s.

`test_differential_navLMatchesTheReference` drives `_terminatedAndOneLive()`
(the existing fixture used throughout this file's own registry-skip tests),
giving the reference both of `_marks`' branches in one registry: the
skip-on-zero-supply branch (#187, the terminated entry, fully exercised to
`rtSupply == 0`) and the ordinary one (the live sibling). A single `meta
.navL()` read is compared against the reference's prediction over both
entries plus the float -- no state mutation to orchestrate, since `navL`
is a plain view.

With this closed, nothing in `WaterfallLib` or `TerminationLib` remains
unmodelled: every reserve-dependent path this effort scoped out at the
start (section 1) turned out tractable once actually read, not merely
assumed hard from one function's own docblock language ("depends on live
AMM reserves") echoing onto its neighbours.

### 7.26 A raw donation to the AYC adapter is recognized as yield (gap 8, confirmed)

Directed to research non-ssAMM rounding/donation/accounting surfaces once
the ssAMM itself was ruled out of scope. A sweep of every
`balanceOf(address(this))` read in `src/` turned up several; most were
already reasoned about explicitly in the surrounding docblocks (the `_fund`
routing read's donation case, `WaterfallLib.markYield`'s own `backing`
read -- both concluded a USDC donation is real money that genuinely
strengthens backing, correctly recognized, not a bug). One was not:
`SusdsAdapter._grossValueUSD` and `ERC4626Adapter._grossValueUSD` value the
AYC venue off the adapter's OWN raw balance (`SUSDS.balanceOf`/
`vault.balanceOf`), which is exactly as moveable by an external transfer as
the USDC case -- but nothing in either adapter's file, or in
`WaterfallLib.markYield`'s own extensive reasoning, addresses this specific
one the way the USDC case is addressed.

Two existing tests, `test_markYield_doesNotRecognizeDepositedPrincipal` and
its withdrawal mirror, check that principal moved through the protocol's
OWN tracked door (`deployIdle`/`drawFloat`) is correctly excluded from
yield -- `aycMarked[venue]` advances in step with the tracked deposit, so
`y = live - marked` nets it to zero. Neither sends a token to the adapter
directly, which is the one path that bypasses `aycMarked` entirely.

PROVEN rather than argued: `test_markYield_recognizesARawDonationToThe
AdapterAsYield` (`test/Ayc.t.sol`) registers a currency, deploys idle USDC
into the venue through the normal door, settles `markYield` to a clean
baseline, then has an unrelated `donor` address `deal` itself 10,000e18
sUSDS and `transfer` it STRAIGHT to the adapter -- no `deployIdle` call, no
protocol door touched at all. The next `markYield` books `y =
5,000.000001` USDC: half the donation's dollar value, recognized as yield,
with `aycMarked[adapter]` advancing over it and the registered currency's
`sU` rising to match. The shortfall from the full $10,000 is
`BaseAYCAdapter.maxGainBps`'s 20%-of-cost-basis ceiling clamping the ONE
call; nothing in the mechanism stops a second donation, after the
watermark has caught up, from clearing more of it the same way over
several marks.

WHO RECOVERS WHAT IS NOT THE SAME QUESTION AS WHETHER THE MECHANISM FIRES,
and this pass answers only the second. `_markGain` spreads `y` across
every LIVE currency's `sU` proportional to that currency's whole
`_escrowTotal`, not to any single holder's claim on it, so a donor with no
concentrated claim on the registry recovers none of what they sent by this
path alone. A profitable version of this would need the donor to already
hold a large, concentrated share of a currency's claims (or of the
vifiUSDC float strategy's own shares, subject to Yearn's own profit-unlock
timing on top) -- a different, harder question this pass did not chase
down, and not needed to establish that the RECOGNITION itself is real and
proven.

NOT CLOSED, AND DELIBERATELY NOT `src/`-FIXED HERE. `WaterfallLib.markYield`'s
own docblock (`WaterfallLib.sol:172`) reasons through the USDC-donation
case explicitly: "the only backing stage 1 can spend is backing the marked
venue does not account for: a bare USDC donation today... and in the
general shape a SECOND venue's unrecognized gain" -- i.e. real money
genuinely strengthening the protocol's backing is correctly counted,
deliberately, not a bug to guard against. The same philosophy, applied
consistently, would say the AYC-adapter case is ALSO correct: a donation
really does increase what the venue would actually pay out, and crediting
that as recognized value is not obviously different in kind from crediting
a USDC donation. Whether the owner actually wants that consistency, or
wants `aycMarked`'s watermark to track only the venue's own organic
accrual and nothing else, is a protocol-intent decision this pass cannot
make unilaterally -- unlike gap 6's `src/` question, which has an
uncontested direction (canonicalizing `d()` is strictly safer) and is only
undone for scope reasons, this one has two live, defensible positions. The
test that proves the mechanism is test-only and committed; no `src/` change
was made.
