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

### 3.3 Swap D band (measured, exact lower edge)

Claim: after any swap, measured `d(reservesAfter) >= d(reservesBefore)`, with no
tolerance, because `_solveReserve` accepts a solved reserve only when
`d(known, solved) >= dInvariant`, the invariant measured from the same reserves the
test measures. Upper edge: `dAfter <= dBefore + (s0 - 1) + (s1 - 1) + 3`, where
`s_i` is leg i's WAD scale and 3 is `MAX_RESERVE_CORRECTION` headroom. The
existing suite (`ssAMMHook.t.sol` `_assertDConserved`) pins tighter upper edges
(0 or one token unit) on four fixed shapes. The fuzz band is deliberately looser.

Reviewer question: is the +3 headroom honest? `_solveReserve` returns the first
`solved` passing the check, so the overshoot in the solved reserve is at most the
first integer above the true root, and 3 is a bound on the walk, not a typical
value. A measured overshoot above the band would be a real finding: report it.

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

### 3.5 Genesis differential equivalence

Claim: `test/differential/genesis_math.py` mirrors the canon composition with one
floor per canon step, on exact fractions, and predicts the two refusals
(`ZeroPoolLeg`, `Infeasible`) in the contract's order. The cliff property to
verify: at Example 5's numbers the rational Proposition 7(iii) boundary is
I_R = 1620/110 = 14.727e18 while the floored construction admits I_R = 15e18 and
refuses 16e18, so the cliff sits one whole-wei premium ABOVE the rational
boundary. That is exactly the rounding-cliff class (the Balancer 8-9 wei state)
and it is pinned on both sides.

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

Reviewer question: check the same cliff on `OtcLib._bookForward`
(`fee = mulDiv(f.filled, c.gamma, 1e18)`, line 204). The OTC fill path has the
identical shape and was left untested. Also check whether splitting an entry has
any second-order effect (rent accrual on `betaShare`, bucket deltas) that makes
splitting WORSE for the splitter than one entry, which would strengthen the
pin.

## 4. Known gaps, deliberately left open

1. No differential models for `OtcLib` pricing, `WaterfallLib` pro-rata, or
   `TerminationLib` claim arithmetic. The differential layer for these is a
   follow-up of the same shape as `genesis_math.py`.
2. No signed-cast regression tripwire (Denaria class). Every existing cast site was
   inventoried and is guarded, but nothing in CI stops a new unguarded
   `uint256(int256(...))`. A `tooling/` grep in the pre-commit and both build
   gates is the follow-up.
3. `_earnedSince` clamps at zero after a re-base following a burn
   (`ssAMMHook.sol:406-410`), documented, still untested by name. A named test
   belongs in `ssAMMLiquidity.t.sol`.
4. No stateful `invariant_`-prefixed Foundry harness. The repo's convention is
   assertion-style tests and this work follows it. A handler-based harness over
   the same ghost properties is a possible follow-up.
5. The share-price monotonicity proof is per-operation-local (state before the
   step against state after it). A whole-sequence single-measure version
   (D-per-share never falling across a withdrawal) is NOT asserted, because the
   Newton solver's 1-wei convergence noise crosses operation types: the exact
   integer inequality holds within a withdrawal for per-leg reserves, and within
   a deposit or swap for measured D, but a mixed-sequence single measure would
   need a tolerance. If you can prove a tolerance-free whole-sequence measure,
   add it.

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
     `RPC_BASE` in `.env`).
   - `forge test --match-path test/Fees.t.sol --match-test test_fees_theEntryFeeFloorsToZeroBelowTheTruncationCliff`.
   - `forge coverage` if you add lines under `src/` (you should not need to).
6. If you add tests, follow the house conventions and keep this branch only.
   Never push to `main`. Conventional Commit types and scopes for any commit:
   `test`, `feat`, `fix`, and the like, with scope `ssamm`, `core`, `vfe`, or
   `oracle` as appropriate.
7. Report findings as: claim under section 3, verdict (holds, fails, unproven),
   evidence, and the file:line. Add new gaps you find to section 4 rather than
   fixing them silently, so the owner sees the full picture.
