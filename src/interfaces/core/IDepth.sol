// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for the core's liquidity in each currency's vpAMM: adding it, removing it, and measuring it
interface IDepth {
    /// @notice Canon's P7 (`core-maths.md:406`), the hub's deploy into AMM depth,
    /// `H_U -> XYZ` = *mint-to-parked* o *balanced push*: `usdcFromHub` dollars leave this
    /// currency's hub, mint a fresh VARQ pair into its parked books, and the largest
    /// balanced slice that mint affords enters the vpAMM at the live `rho`.
    /// @dev THE ROW IS `(+u, +u*lambda, 0, 0, -u | +u(1-lambda), 0)` (`core-maths.md:406`)
    /// AND IT IS `E_U`-NEUTRAL: `Delta S_U = +u` against `Delta H_U = -u`, so the identity
    /// `Delta E_U = Delta S_U + Delta Q_U + Delta B_U + Delta H_U` closes at zero. `A_U` is
    /// untouched — this passage spends committed capital, never float — and no dollar leaves
    /// the contract, so the singleton bound's `aU + Sum(sU + hU)` is invariant across it.
    /// @dev THE ROW'S `C_U` TERM IS WIRED AND IT IS LIVE. Canon's P7 carries
    /// `Delta C_U = +u(1-lambda)` (`:603`) — the above-par premium an issuance pays when the
    /// funding rule throttles it. Nothing here books it, and nothing here needs to:
    /// `C_U = S_U - S_R` (`core-maths.md:72`) is derived, so this call's `Delta S_U = +u`
    /// against `_mintLegs`' `Delta S_R = +u*lambda` IS that term, for any `lambda` the rule
    /// ever produces. `cU(id)` moves across a P7 by exactly `u(1-lambda)` — up in a
    /// devaluation, down in a strengthening — with no credit written anywhere.
    /// @dev IT IS THEREFORE A `C_U` SPENDER AS WELL AS A FILLER, and it is the larger one:
    /// canon's actor here is the Allocator, so P7 sizes are set by policy rather than by
    /// whatever a user brings. At `FR > 1` this path draws the subsidy down, and I2's budget
    /// bounds what it may spend — canon's split governs "all lambda-paying issuance — P1
    /// expansions and P7 deploys alike" (`:236`), and this row inherits it from the one
    /// shared `_mintLegs` rather than repeating it. `u` above `C_U/(lambda-1)` deploys in two
    /// legs and lands the purse on exactly zero, the same as a P1 of the same size.
    /// @dev IT IS NOT SUPPLY-NEUTRAL, AND A READING THAT SAYS SO HAS CONFUSED THE COMPOSITE
    /// WITH ITS SECOND LEG. Canon `:608` says P7's "parked-to-pool transfer leg moves no
    /// supply at all" — the PUSH leg, which is the balanced slice below. The MINT leg
    /// carries `Delta S_R = +u*lambda` explicitly in the Theorem 1 table (`:603`) and
    /// `Delta S_F = +u*O_R` in the P7 bullet (`:406`, `Z_F += u O_R`). What is assertable,
    /// and what the tests assert, is that the supply change across this whole call is the
    /// mint leg's AND NOTHING ELSE — which is the property that catches an extra mint or
    /// burn sneaking into a relocation.
    /// @dev CANON'S SLICE IS NOW LITERAL RATHER THAN REDUCED, which is a strengthening of
    /// this note and not a change to a line below it. `q = min(u*lambda, u*O_R/rho)` used to
    /// collapse to `min(u, u*O_R/rho)` because lambda was pinned; `_mintLegs` now hands this
    /// function `u*lambda` and `u*O_R` themselves, so the two arguments to the `min` ARE
    /// canon's, and its fiat-surplus test `O_R^2 >= rho*P_R` is read at the live `lambda = FR`
    /// it was written for. Neither is coded as a branch: `getLiquidityForAmounts` takes
    /// that `min` by construction (it is the smaller of the two legs' liquidities), so the
    /// fiat-surplus and fiat-bound cases are one line, exactly as canon claims ("one rule, no
    /// cases, no shortfall").
    /// @dev THE SLICE IS SIZED OFF THIS MINT'S OWN PROCEEDS, not off the whole parked books,
    /// and canon's `q` is written in `u` for that reason. Offering the standing `(Z_R, Z_F)`
    /// would let P7 sweep inventory that arrived by some other row into the pool — a second,
    /// unrowed relocation riding on this one.
    /// @dev `navL()` DOES NOT MOVE ACROSS THIS CALL WHILE `O_R = P_R`, AND THAT CONDITION IS
    /// LOAD-BEARING RATHER THAN INCIDENTAL. Writing the vault's whole mark as
    /// `S_R - V_F(W_F)` (canon's Proposition 1, quoted inside Proposition 8's own proof at
    /// `:669`), this call subtracts `u` from
    /// `hU`, adds `u` to `S_R`, and leaves `W_F` alone — so the only residue is
    /// `W_F*(1/D - 1/D')`, which is zero exactly when the mint leaves `P_R` where it found
    /// it, i.e. when `lambda*P_R = O_R`. At the live `lambda = FR = P_R/O_R` that reads
    /// `P_R^2 = O_R^2`, so the condition is still exactly `O_R = P_R` — the funding rule
    /// changed how the point is reached, not which point it is. It is where this POC sits
    /// while the oracle holds: genesis opens at `P_R = O_R` (`GenesisMath.f0 = X_R*O_R`),
    /// every leg that mints here mints fiat at `O_R` against R at `lambda`, which is
    /// `P_R`-preserving exactly at parity, and every leg that burns is `P_R`-neutral
    /// (Proposition 5). A rate move takes it off that point, and then P7 does move `navL`. Off that point P7 DOES move `navL`, in the direction canon intends —
    /// a mint above the protocol rate dilutes the circulating claim `V_F(W_F)` and the
    /// difference accrues to the vault — and calling that a defect would be calling canon's
    /// funding rule one.
    /// @dev ALLOCATOR-GATED AT `VifiKeeper.addDepth`, for `pushToHub`'s reasons and no others:
    /// canon's actor is the Allocator (`:603`, the P7 row's actor column), and this is an
    /// operation rather than a pointer, so it is repeatable. This copy admits only the bound
    /// keeper (D112): the push touches the pool, so it runs inside the keeper's lock (D104, D109).
    /// @dev BOUNDED BY `c.hU` AND REVERTING WITH `PullExceedsHub`, the same error
    /// `pullFromHub` carries, rather than a near-duplicate: this is a second claim on the one
    /// hub ledger, exactly as `pushToHub` is a third claim on the one float ledger and
    /// reuses `DrawExceedsMax` for it.
    function addDepth(bytes32 id, uint256 usdcFromHub) external returns (uint256 rPooled, uint256 fPooled);

    /// @notice Canon's P8 (`core-maths.md:407`), the de-risk in the other direction,
    /// `XYZ -> H_U` = *balanced pull* o *exercise-from-parked*: converts `rOut` of this
    /// currency's redemption tokens back into hub dollars, draining the parked book first and
    /// reaching into the pool only for the shortfall.
    /// @dev THE ROW IS `(-r, -r, 0, 0, +r | 0, 0)` AND IT IS `E_U`- AND `C_U`-NEUTRAL.
    /// `Delta S_U = -r` against `Delta H_U = +r`; `Delta C_U = 0` because escrow and supply
    /// fall together; and `P_R` is untouched by Proposition 5's argument — the exercise burns
    /// `r` R against exactly `r*P_R` F, so `(S_F - r P_R)/(S_R - r) = P_R`. A de-risk that
    /// repriced the currency would be charging the remaining holders for the allocator's
    /// convenience.
    /// @dev THE PARKED LAYER DRAINS FIRST, and canon's reason is structural rather than a
    /// preference (`:377`): the parked books "sit one step from USD", so out-flows drain them
    /// by construction and the pool last. Fiat-backed `Z_R` is spent before `X_R` moves;
    /// `min(Z_R, Z_F/P_R)` bounds that first leg so a fiat-limited book can reach the pool.
    /// @dev NO NAKED BURN EXISTS HERE. Canon's guard (`:407`): "`Z_R` leaves only by
    /// exercise-with-fiat (neutral) or termination cancellation — no naked burn ... a burn
    /// without exercise would reprice (`P_R = S_F/S_R` rises) and is a new instrument
    /// requiring its own ratification". So the fiat leg is not optional and its shortfall is
    /// a refusal (`ParkedFiatShortfall`), never a smaller burn.
    /// @dev `navL()` DOES NOT MOVE ACROSS THIS CALL, unconditionally — unlike P7, this leg
    /// needs no rate condition. Canon's E-8 guard (a) (`:409`): exercising `z` parked R
    /// "consumes marks `V_R(z) + V_F(z P_R) = z*rho/D + z*P_R/D = z` and yields `z` USD",
    /// which is why P8 "is a NAV-neutral reclassification at every step". The marks fall by
    /// exactly the dollars the hub gains, and the balanced pull that precedes the exercise
    /// moves the same value from the position mark to the parked mark at one `D`.
    /// @dev THE BOUND IS THE POINT: `Delta_R <= S^res_R` (Definition 8, `:379`; the removal
    /// bound is stated at `:385`), so the pool
    /// retains at least `Delta^max_R = x(W_F)` — the redemption depth the entire circulating
    /// supply would consume if it contracted at once. It reads on the POOL leg alone, not on
    /// `rOut`: parked R is not purchasable, so spending it cannot degrade what a departing
    /// holder can buy. `residualDepth(id)` computes it off `ExitMath.optimalR`, the same root
    /// `contraction` prices its exit with.
    /// @dev WHEN `P_R > rho`, THE BOUND CANNOT BE THE BINDING ONE — MEASURED AND PROVED, see
    /// `residualDepth`. The fiat the exercise needs runs out strictly earlier than the
    /// residual does, so `ParkedFiatShortfall` is what a caller reaching for too much
    /// actually hits unless the residual is checked FIRST, which is why it is. The order is
    /// deliberate: the residual is the senior claim (user redeemability), the parked fiat is
    /// a feasibility question, and a refusal should name the senior one.
    /// @dev IT EXERCISES WHAT THE PULL ACTUALLY DELIVERED, which is `rOut` or a wei under it,
    /// and RETURNS BOTH so the caller is never left to assume. v4 rounds a removal DOWN
    /// (`SqrtPriceMath.getAmount0Delta`'s `int128` overload, `:268`), so asking the pool for
    /// `Delta_R` can return `Delta_R - 1`; exercising the request rather than the delivery
    /// would underflow `zR` by that wei or, worse, book a burn the books did not fund.
    /// @dev THE DOLLAR LEG FLOORS TO 6 dp AND THE RESIDUE STAYS PROTOCOL-SIDE, exactly as
    /// `contraction`'s does: `S_R` falls by the full WAD `r` while `S_U` falls by `r` floored,
    /// so `C_U = S_U - S_R` rises by under one raw USDC unit per call. Favour-the-protocol,
    /// and the same order of dust every 6dp/18dp boundary in this contract already carries —
    /// booked rather than lost, since `navL()` reads `C_U` (`CoreLib.headroom`).
    /// @dev THE BODY IS `AirlockLib.removeDepth`, DELEGATECALLED, and `realizeForLoss` reaches
    /// the same door -- which is what keeps canon's stage 3a a composition of P8 rather than a
    /// second copy of it. `addDepth` above did NOT move, and the asymmetry is canon's: P7's mint
    /// leg is "funding-**active**, paying `lambda` like any expansion" (`core-maths.md:406`) and
    /// I2's split "governs **all** `lambda`-paying issuance -- P1 expansions and P7 deploys
    /// alike" (`:236`), so moving it would put the two halves of that one sentence in two files.
    /// P8 pays no `lambda` at all -- it is "`P_R`-neutral and `C_U`-neutral throughout" (`:407`).
    function removeDepth(bytes32 id, uint256 rOut) external returns (uint256 rExercised, uint256 usdcToHub);

    /// @notice Canon's removal bound `S^res_R` for one registered currency, WAD: what a P8 may take
    /// out of the pool while leaving `Delta^max_R = x(W_F)` behind.
    /// @dev Body in `CoreLib.residualDepth`, shared with `AirlockLib`, whose `removeDepth` enforces
    /// the same bound it publishes. One source is what makes the refusal boundary and this number
    /// the same number by construction rather than by agreement.
    /// @dev REACHED THROUGH `AirlockLib.residualDepth` BY `DELEGATECALL` (for EIP-170): once
    /// `liquidCapacity` moved there, this getter was the only inlined copy of the body left here.
    function residualDepth(bytes32 id) external view returns (uint256);

    /// @notice Canon's EFFECTIVE gauge `liquid^eff` (`core-maths.md:774`) for one registered
    /// currency, USD 6 dp: `z* + r*`, the dollars a single `removeDepth` (P8) can actually
    /// raise out of this VFE's positions. It is the weight canon's stage 3a apportions an
    /// impairment residual by -- "pro-rata across all VFEs' liquid realizable capacity (the
    /// effective gauge `z* + r*`, USD-raised)" (`:429`).
    /// @dev IT MEASURES THE CAPACITY *INCLUDING* WHAT THE PULL ITSELF SUPPLIES, and the
    /// distinction is the whole reason the number is not simply `Z_R + S^res_R`. Canon fixes a
    /// deterministic routing order -- "parked first, pool second" (`:774`) -- and `removeDepth`
    /// implements exactly it: first exercise `z* = min(Z_R, Z_F/P_R)` parked R against parked
    /// fiat, then pull a balanced slice from the pool, whose OWN fiat leg `rho` per R co-funds
    /// the exercise of the R it comes with. So `r*` is a post-pull quantity by construction, and
    /// a gauge that measured the pre-pull state instead would read `z*` alone and understate a
    /// live VFE by the whole pool leg.
    /// @dev THE GAUGE AND P8 USE THE SAME PARKED LIMIT, `z* = min(Z_R, Z_F/P_R)`. A funded
    /// P7 after a strengthening can leave `z* < Z_R` and `P_R <= rho`, so a request below
    /// `Z_R` can still need a pool pull. Splitting at `Z_R` alone would skip the fiat the
    /// gauge includes and revert `ParkedFiatShortfall` (audit finding 13). The regression in
    /// `Realization.t.sol` reaches this state through funding, P6 and P7, without writing books.
    /// @dev THE TWO BRANCHES ARE CANON'S, VERBATIM (`:774`), and the sign of `P_R - rho` selects
    /// between them:
    ///     `P_R > rho`:  `r* = min(S^res_R, (Z_F - z* P_R)/(P_R - rho))`
    ///     `P_R <= rho`: `r* = S^res_R`
    /// The first is the fiat budget: `z* + Delta_R` R costs `(z* + Delta_R) P_R` of fiat and is
    /// funded by `Z_F + rho*Delta_R`, so the exercise is affordable only while
    /// `Delta_R <= (Z_F - z* P_R)/(P_R - rho)` -- `residualDepth`'s own docblock derives it and
    /// `Depth.t.sol`'s `_parkedFiatCeiling` measures it. In the second "the pool slice brings
    /// MORE fiat than the exercise needs ... that regime is more liquid, not less" (`:774`), the
    /// budget cannot bind and only Definition 8's removal bound is left.
    /// @dev `r*` IS NOT `residualDepth(id)`, EASY AS CANON IS TO READ THAT WAY. Canon
    /// writes `r*` as the `min` above; `S^res_R` is only its senior arm. `residualDepth`'s
    /// docblock proves from Lemma 3 (`:389`) that the fiat arm is STRICTLY the smaller for every
    /// `W_F > 0` IN R WHEN `P_R > rho` -- the two coincide only at canon's fully-exited currency (`:406`) -- so
    /// the `min` resolves to the budget in that regime with MATERIAL
    /// fiat in circulation. Below roughly `W_F = 4.8e8` wei it resolves to neither reliably:
    /// `residualDepth`'s second docblock measures why, and the answer is that it stops mattering
    /// there because both arms floor to the same 6-dp gauge. Measured on `Realization.t.sol`'s
    /// fixture: `S^res_R` is 40,115.97 R against
    /// an `r*` of 38,947.37 R, and after one maximal P8 the gauge is ZERO while `residualDepth`
    /// still reports 2,471.44 R. Sizing stage 3a off `S^res_R` would demand dollars from a VFE
    /// that cannot raise a cent and `removeDepth` would answer `ParkedFiatShortfall`. THIS is the
    /// term the superseded `terminate` guard overstated -- not `z*`, which equals `c.zR` on
    /// that fixture before the maximal pull.
    /// @dev `H_U` AND `Q_U` ARE DELIBERATELY NOT IN IT, though canon's Tier-2 sourcing form adds
    /// them (`liquid^eff_c = z* + r* + H_U + Q_U`, `:774`). Stage 3 is reached only once stage 2
    /// has spent `A_U -> H_U -> Q_U -> C_U` to the unit (`:429`, and `WaterfallLib._vaultClaimTotal` is what
    /// `terminate` and `markYield` measure that with), so those two buckets are empty by the time
    /// this number is asked for. Including them would double-count the claim the ladder has
    /// already absorbed.
    /// @dev THE `min` ON `z*` AND THE `terminated` EARLY RETURN BOTH STAY. On the original
    /// genesis fixture, `Z_R` binds: `Z_F - Z_R P_R` is invariant under `_mint`, `expansion`
    /// at oracle parity, and `contraction` (a constant
    /// 37,000 R of surplus parked fiat on `Realization.t.sol`'s fixture across all three), shrinks
    /// only under a pool-reaching `removeDepth`, and reaches zero exactly at the removal this
    /// gauge sizes -- which is where `ParkedFiatShortfall` already stands. The other arm can
    /// bind on a live strengthening P7, as the regression now proves. It also binds on a
    /// TERMINATED entry: `terminate` exercises `Z_F` to the wei and leaves
    /// `Z_R = W_F/P_R` standing as the senior reserve, so `Z_F/P_R` is zero against a `Z_R` of
    /// 10,500 R. Each alone was inert in the original suite -- dropping either left it at 424
    /// green -- and dropping BOTH underflows `Z_F - z* P_R` on that entry into an unnamed panic,
    /// which two tests catch. AGENTS.md section 11 admits a guard when "a call can plausibly
    /// succeed while violating it"; here the call cannot even fail cleanly without the pair.
    /// @dev A TERMINATED VFE CONTRIBUTES ZERO, and the pattern is `WaterfallLib._escrowTotal`'s -- its
    /// docblock carries the argument, canon's `:848` "held static awaiting collection" plus
    /// `univifi/AUDIT.md:159`. Theorem 2 has already realized that entry's position equity, so
    /// there is none left for stage 3a to reach. It is a statement about a functioning venue and
    /// not an identity that happens to vanish, which is why it is written rather than inferred --
    /// and stage 4 will need the opposite set, per `WaterfallLib._escrowTotal`'s own split.
    /// @dev IT FLOORS TO 6 dp AND `terminate`'s OWN CAPACITY CEILS, WHICH IS NOT AN INCONSISTENCY.
    /// The two answer opposite questions. This one is a quantity stage 3a will DEMAND, so
    /// over-stating it asks a VFE for dollars P8 cannot deliver; `removeDepth` floors the same
    /// boundary (`usdcToHub = rExercised / USDC_TO_WAD`), so the floor is what makes the gauge
    /// agree with what actually lands in `H_U`. `terminate`'s figure is a REFUSAL threshold, where
    /// over-stating shuts a marginal door rather than opening one. Both round away from acting.
    /// @dev R IS RAISED AT PAR AND THAT IS WHY THE UNIT CONVERSION IS A DIVISION AND NOT A MARK.
    /// Definition 3 (`:67`): "exercising `Delta_R` tokens pays exactly `Delta_U = Delta_R`
    /// dollars". The gauge "quotes USD raised -- every exercised R yields par" (`:774`), so both
    /// legs are WAD R and `USDC_TO_WAD` is the whole of the conversion. A caller sizing a P8 off
    /// this must multiply back by `USDC_TO_WAD`, never re-derive the WAD figure: the floored
    /// product is the request this view has actually proved feasible.
    /// @dev THE BODY IS `AirlockLib.liquidCapacity`, DELEGATECALLED (for EIP-170): the
    /// gauge sizes P8 and lives beside it. The reasoning above is the gauge's and stays here, at
    /// the door a reader meets.
    function liquidCapacity(bytes32 id) external view returns (uint256);

    /// @notice The same gauge summed over the LIVE registry, USD 6 dp -- the denominator of
    /// canon's stage-3a apportionment (`core-maths.md:429`).
    /// @dev IT SUMS THE FLOORED PER-VFE FIGURES RATHER THAN FLOORING THE SUM, so
    /// `liquidCapacityTotal() == Sum_i liquidCapacity(i)` over the live set EXACTLY. A pro-rata
    /// split needs that identity: with the sum floored instead, the shares could total one unit
    /// more than the denominator they were drawn against and the last VFE would be asked for a
    /// dollar the gauge never promised.
    /// @dev THE LIVE SET IS `liquidCapacity`'s OWN EARLY RETURN, not a second `terminated` read
    /// here. One place decides what a closed venue contributes, which is what stops this sum and
    /// the per-VFE view disagreeing about a registry they both enumerate.
    /// @dev UNBOUNDED ENUMERATION, exactly `navL()`'s and `WaterfallLib._escrowTotal`'s. Recorded there.
    function liquidCapacityTotal() external view returns (uint256 total);

    /// @notice The booked value of the core's vpAMM position for a registered currency,
    /// USDC 6 dp.
    /// @dev Ledger-based, per canon: it reads the position's liquidity out of the
    /// PoolManager under this contract's own key (owner `address(this)`, full range, salt `0`,
    /// D109) and values the two legs at the live price off the entry's own
    /// `vpammKey`/`ftIsCurrency0` and its own `D` (`dMark(id)`). It never reads a token
    /// balance, so a stray transfer into this contract cannot inflate it, and it is not
    /// booked at cost, so it is a real reconciliation rather than a restatement of what
    /// `registerCurrency` drew from the float.
    /// @dev The POSITION alone. It is one of the three terms `navL()` sums per currency,
    /// not the whole of a currency's contribution -- the parked books `Z_F` and `Z_R` are
    /// the other two, and `_marks(id)` is where all three are taken off one read of `D`.
    /// @dev The legs are marked with core-maths section 3 Definition 4, NOT valued at par
    /// and added: `registerCurrency` mints `Y_F` FT and `X_R` RT as the two legs of the
    /// same position, so pricing each at par double-counts and reads exactly 2x.
    /// Definition 4 is the unique linear family that is additive, exhausts exactly `S_R`,
    /// and prices R against F at the pool ratio; Corollary 1 gives the pool's mark as
    /// `V_R(X_R) + V_F(Y_F)`, which by Lemma 1 is two equal-valued legs.
    /// @dev NOT monotonically rounded down: `dMark(id)` floors the DENOMINATOR of both
    /// marks, which biases them up rather than down. The bias is bounded by magnitude —
    /// each mulDiv floors by under 1 wei of WAD — and the final floor to 6 dp discards
    /// twelve decimal digits, many orders coarser than that bias, so it cannot reach the
    /// last digit returned.
    /// @dev No early return for "no pool yet" or "nothing deployed": `registerCurrency`
    /// writes the entry, initialises nothing (the factory has already opened the pool)
    /// and mints the position in the same transaction, refusing a zero-liquidity mint by
    /// name (`NoLiquidityMinted`) -- so a registered id always names an initialised pool
    /// holding a live position, and an unregistered one reverts `UnknownCurrency` out of
    /// `_currency`, which is the right answer to a question about a currency that does
    /// not exist.
    /// @dev THE BODY IS `WaterfallLib.navLP`, DELEGATECALLED, with `_marks` beside it (for
    /// EIP-170).
    function navLP(bytes32 id) external view returns (uint256);
}
