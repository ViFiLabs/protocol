# Mutations for `MetaVifi` (`src/MetaVifi.sol`)

Each numbered file breaks the contract above with one fault, a single focused edit unless the mutant is marked with more; the listed rule(s) caught it. <!-- Generated from the mutant files; do not edit by hand. -->

Entries under this group also break files it consumes: `certora/munged/lib/OtcLib.sol`, `src/interfaces/core/ICustodian.sol`, `src/lib/AirlockLib.sol`, `src/lib/AycLib.sol`, `src/lib/CoreLib.sol`, `src/lib/MintLib.sol`, `src/lib/TerminationLib.sol`, `src/lib/WaterfallLib.sol`, `src/math/ExitMath.sol`.

| # | What we test |
|---|---|
| [1848](#metavifi-1848) | a registration refuses an id that is not yet registered, so no currency can ever be registered on a free id.<br>Caught by: [`rcMvTheCoreCanRegisterACurrencyOnTheFreeId`](../../specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_reachability.spec#L27) |
| [2098](#metavifi-2098) | an excess-headroom conversion is refused while the protocol or that currency is paused.<br>Caught by: [`rcMvConvertExcessHeadroomRunsWhilePaused`](../../specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_reachability.spec#L28) |
| [2208](#metavifi-2208) | a float draw is capped by the whole float, not by the float the unbooked loss leaves.<br>Caught by: [`hlMvADrawPastTheFloatALossAboveTheDustLeavesIsRefused`](../../specs/MetaVifi/MetaVifi_high_level_float/MetaVifi_high_level_float_draw_dust.spec#L10) |
| [2265](#metavifi-2265) | the defend gate's Curator test is negated, so a Curator takes the Allocator's capped path.<br>Caught by: [`rcMvACuratorsDefendCanPassTheAllocatorsCap`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level.spec#L202) |
| [2362](#metavifi-2362) | the conversion refuses an escrow above its cap instead of one within it, so no excess ever reaches the hub.<br>Caught by: [`rcMvAnyCallerCanConvertExcessOverANonzeroCap`](../../specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_reachability.spec#L45) |
| [2364](#metavifi-2364) | an enforced termination reports the close without reading the clock, so every keeper call terminates the currency.<br>Caught by: [`rcMvAnEnforcedTerminationCanReturnOnAnotherReport`](../../specs/MetaVifi/MetaVifi_termination/MetaVifi_mark_termination_enforce_close_report_reach.spec#L20) |
| [2517](#metavifi-2517) | only the keeper can convert a currency's excess headroom: the conversion gains a role check.<br>Caught by: [`rcMvAnyCallerCanConvertExcessOverANonzeroCap`](../../specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_reachability.spec#L45) |
| [2611](#metavifi-2611) | a rent claim is paid in full from the Beta book, up to what it holds, instead of its share over the Beta book and the written-off rent, so whoever claims first bears none of the write-off.<br>Caught by: [`hlMsRentClaimPaysTheClaimableRentProRataToTheRentBook`](../../specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_rent_pro_rata.spec#L31) |
| [2651](#metavifi-2651) | setOtcPrices loses its governance gate, so any caller moves the OTC door prices. The prover's example starts where the code cannot be; the break is shown on exact integers from a real start by two independent calculations.<br>Caught by: [`acMvOnlyTheGovernanceMovesTheOtcPremiumLimit`](../../specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_access_control.spec#L92) |
| [2683](#metavifi-2683) | a vault draw past the ceiling is let through for a loss of any size, not only for the rounding dust, so a draw past the float a real loss leaves goes through.<br>Caught by: [`hlMvADrawPastTheFloatALossAboveTheDustLeavesIsRefused`](../../specs/MetaVifi/MetaVifi_high_level_float/MetaVifi_high_level_float_draw_dust.spec#L10) |
| [2842](#metavifi-2842) | the vault's float draw and its interface line take ether, so a draw carrying ether goes through.<br>Caught by: [`rvMvDrawFloatRefusesACallWithEther`](../../specs/MetaVifi/MetaVifi_raise/MetaVifi_capacity_draw.spec#L57)<br>Two-edit mutant: one fault, written in two places of the code |
| [2871](#metavifi-2871) | a venue loss the free float covers is not taken from the float, so the books pay it. The prover's example starts where the code refuses the claim; the break is shown on exact integers from a fully backed start by two independent calculations. The run was on MV-VT-08a's first text, of 23.12; its bound at the failing call, claimRent, is unchanged since, and only writeDown got a new one.<br>Caught by: [`vtMvLiveFeeBookFallsOutsideTheMarkAtMostByTheVenueLossPastTheFloat`](../../specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_venue_loss_restatements.spec#L13) |
| [2880](#metavifi-2880) | the float pays its part of a venue loss and the books are charged the whole loss as well.<br>Caught by: [`hlMvARentClaimTakesFromTheOtherBooksAtMostTheVenueLossPastTheFloat`](../../specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_fiat_claim_books_venue_loss_restatements.spec#L12) |
| [2894](#metavifi-2894) | a write-down no longer sets the venue's watermark, so the watermark keeps what the loss branch left.<br>Caught by: [`hlMvAWriteDownSetsTheVenuesWatermarkToTheWrittenValue`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venues_issue_restatements.spec#L36) |
| [2895](#metavifi-2895) | a write-down no longer checks that the venue is listed.<br>Caught by: [`rvMvAWriteDownRefusesAVenueOffTheList`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venues_issue_restatements.spec#L48) |
| [2896](#metavifi-2896) | a write-down accepts a value equal to the venue's watermark.<br>Caught by: [`rvMvAWriteDownRefusesAValueNotBelowTheWatermark`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venues_issue_restatements.spec#L59) |
| [2897](#metavifi-2897) | a write-down no longer needs a silence that a mark has stamped.<br>Caught by: [`rvMvAWriteDownRefusesAVenueNoMarkFoundSilent`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venues_issue_restatements.spec#L70) |
| [2898](#metavifi-2898) | a write-down no longer waits until the freeze window is within a day of its end.<br>Caught by: [`rvMvAWriteDownRefusesBeforeTheFreezeWindowNearsItsEnd`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venues_issue_restatements.spec#L81) |
| [2899](#metavifi-2899) | a write-down no longer refuses a venue whose own read is trusted now. The prover's example starts where the code cannot be; the break is shown on exact integers from a real start by two independent calculations.<br>Caught by: [`rvMvAWriteDownRefusesAVenueWhoseReadIsTrusted`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venues_issue_restatements.spec#L94) |
| [2900](#metavifi-2900) | the gain one mark may book counts the whole time since the last mark, no longer at most a week.<br>Caught by: [`hlMvAMarkBooksAtMostAWeekAtTheTopGainRateOnTheLargerBase`](../../specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_yield_and_loss_issue_restatements.spec#L16) |
| [2911](#metavifi-2911) | a raise cuts a closed currency's escrow and does not record what it cut. The prover's example starts where the code cannot be; the break is shown on exact integers from a real start by two independent calculations.<br>Caught by: [`vtMvClosedEscrowWithItsCutFallsOnlyByAFiatClaim`](../../specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_raise_cut.spec#L13) |
| [2938](#metavifi-2938) | the square root in the exit size counts one of its three sides once instead of twice.<br>Caught by: [`exitMathOptimalRAtTheGenesisBooksIsTheCodesSize`](../../specs/MetaVifi/MetaVifi_math_exit/MetaVifi_exitmath_genesis_exit_point_lemma.spec#L8) |
| [2939](#metavifi-2939) | the desk's reverse fill buys at the oracle's mint rate, not at the pool's higher price.<br>Caught by: [`hlMvAWholeReverseFillPaysAtMostWhatAnExpansionChargesAtOnePoint`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_otc_whole_fill_point.spec#L31) · [`rcMvTheDeskCanTakeAWholeContractionAtOnePoint`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_otc_whole_fill_point.spec#L66) |
| [2940](#metavifi-2940) | the desk's forward fill adds the fee to the dollars it prices instead of taking it off.<br>Caught by: [`hlMvAWholeForwardFillGivesNoMoreFtThanTheExitMarkAtOnePoint`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_otc_whole_fill_point.spec#L48) · [`rcMvTheDeskCanTakeAWholeExpansionAtOnePoint`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_otc_whole_fill_point.spec#L79) |
| [2946](#metavifi-2946) | an expansion's mint charges its fee twice, so less of the caller's USDC mints.<br>Caught by: [`rcMvTheDeskCanPartlyFillAnExpansionAtOnePoint`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_otc_opening_price_point.spec#L47) · [`rcMvAnExpansionWithTheDeskShutGivesTheVarqLegsFtAtOnePoint`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_otc_opening_price_point.spec#L61) |
| [2952](#metavifi-2952) | a closed venue retires with any watermark, no longer at most the rounding reserve.<br>Caught by: [`hlMvTwoRetiredVenuesTakeAtMostThreeUnitsPastTheReserve`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_delist_two_retirements_dust.spec#L13) |
| [2954](#metavifi-2954) | after a venue refuses a part, the core asks it for the same part again, not for its whole value.<br>Caught by: [`rvMvAPayoutRefusedInPartIsPaidFromTheVenuesWholeValue`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_pocket_whole_value.spec#L16) · [`rcMvAPayoutCanCompleteAfterTheFirstVenueRefusesAPart`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_pocket_whole_value.spec#L35) |
| [2959](#metavifi-2959) | a payout funded by two venues returns only the loss of the last one.<br>Caught by: [`utMvAPayoutsFundingCoversTheAmountAndReturnsWhatItsPullsLost`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_charge.spec#L43) |
| [2960](#metavifi-2960) | a payout's venue funding always answers that nothing was lost.<br>Caught by: [`utMvAPayoutsFundingCoversTheAmountAndReturnsWhatItsPullsLost`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_charge.spec#L43) · [`rcMvAPayoutsFundingCanBeCharged`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_charge.spec#L56) |
| [2961](#metavifi-2961) | the square root in the exit size counts one of its three sides once instead of twice.<br>Caught by: [`exitMathOptimalRAfterAPurchaseOf1000UsdcIsTheCodesSize`](../../specs/MetaVifi/MetaVifi_math_exit/MetaVifi_exitmath_round_trip_point_lemma.spec#L8) |
| [2963](#metavifi-2963) | the square root in the exit size counts one of its three sides once instead of twice.<br>Caught by: [`exitMathOptimalRAfterAPurchaseOf50500UsdcIsTheCodesSize`](../../specs/MetaVifi/MetaVifi_math_exit/MetaVifi_exitmath_round_trip_fall_point_lemma.spec#L8) |
| [2969](#metavifi-2969) | a venue whose withdrawal refuses stops the payout instead of being skipped.<br>Caught by: [`rvMvFundSkipsAVenueThatRefusesToPay`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice.spec#L159) |
| [2970](#metavifi-2970) | a mark walks one place past the end of the venue list, so every mark reverts.<br>Caught by: [`rcMvAMarkWithOneVenueCanComplete`](../../specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_yield_and_loss_issue_restatements.spec#L80) |
| [2978](#metavifi-2978) | a payout its two venues leave short ends quietly, instead of being refused.<br>Caught by: [`rvMvFundRefusesWhenTheSecondVenueHoldsLessThanItDelivers`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice.spec#L179) · [`rvMvFundRefusesWhenIdleAndTheSecondVenueFallShort`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice.spec#L196) |
| [2979](#metavifi-2979) | a payout checks a venue's first ask for the gas of one withdrawal, not of two.<br>Caught by: [`rvMvFundRefusesWhenTheGasMissesAVenuesAsk`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice.spec#L211) |
| [2997](#metavifi-2997) | a rent claim is taken from the escrow, not from the rent book.<br>Caught by: [`vtMvClosedEscrowWithItsCutFallsOnlyByAFiatClaim`](../../specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_raise_cut.spec#L13) |
| [3099](#metavifi-3099) | the vault's liquidity report gives the larger of the payable float and the reservation as backing.<br>Caught by: [`rcMvAManagerFeeCallCanStartWhileTheVaultRefusesItsRedeemers`](../../specs/MetaVifi/MetaVifi_reverts_redeemers_refused/MetaVifi_reverts_fee_call_while_redeemers_refused_reach.spec#L15) |
| [3113](#metavifi-3113) | a venue that reports nothing payable is taken at its word and not asked.<br>Caught by: [`rcMvTwoVenuesReportingZeroCanPayAPayoutInTwoSteps`](../../specs/MetaVifi/MetaVifi_venues_payable/MetaVifi_venue_slice_payable_fund_two_zero_reports_example.spec#L28) |
| [3144](#metavifi-3144) | a raise closes every live currency, also once the vault's claim covers the loss again.<br>Caught by: [`hlMvAFirstLossAndItsClaimLeaveTheBooksTheSecondStartsFrom`](../../specs/MetaVifi/MetaVifi_raise/MetaVifi_raise_slice_first_loss_books.spec#L41) · [`rcMvAHolderCanClaimAfterAFirstLossClosesOneCurrency`](../../specs/MetaVifi/MetaVifi_raise/MetaVifi_raise_slice_first_loss_books.spec#L69) |
| [3151](#metavifi-3151) | a contraction refuses to run while the vault's drawable float is below its reservation.<br>Caught by: [`rcMvAnExitCanBePaidWhileTheRedeemersWait`](../../specs/MetaVifi/MetaVifi_reverts_redeemers_refused/MetaVifi_reverts_contraction_while_redeemers_refused_point.spec#L68) |
| [3152](#metavifi-3152) | a depth addition that has liquidity to add adds none, and its tokens stay parked.<br>Caught by: [`rcMvADepthAdditionCanRefillADrainedPoolAtItsOldPrice`](../../specs/MetaVifi/MetaVifi_high_level_depth/MetaVifi_high_level_depth_addition_leftover_pool_point.spec#L55) |
| [3153](#metavifi-3153) | the desk sells its fiat at the mint price and forgets the block's and the live street price.<br>Caught by: [`rcMvTheDeskCanFillAWholePurchaseAfterASaleInItsBlock`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_otc_same_block_fill_point.spec#L57) |
| [3154](#metavifi-3154) | a purchase pays out only the minted fiat tokens, and the ones the pool swapped back stay parked.<br>Caught by: [`rcMvTheSamePurchaseWithTheDeskShutCanGiveMoreTokens`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_otc_same_block_desk_shut_point.spec#L30) |
| [3159](#metavifi-3159) | an exit is sized by the audited formula, which rounds its square and its root down.<br>Caught by: [`hlMvAnExitsSizeIsAtMostTheExactSmallerRoot`](../../specs/MetaVifi/MetaVifi_math_exit/MetaVifi_math_slice_exit_root.spec#L9) |
| [3164](#metavifi-3164) | the core's theta sync answers the hook on a terminated currency, so a swap there is no longer refused. The caught example names the swapper as address 0, which the pool manager never passes; the hook only prints it in its event.<br>Caught by: [`rvMsAStableSwapRefusesATerminatedCurrency`](../../specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_swap_refusal.spec#L10) |
| [3165](#metavifi-3165) | the reverse fill buys fiat at the mint price, which a lower print lowers, not at the street price. The prover's example uses quotients the code cannot give; the break is shown on exact integers by two independent calculations.<br>Caught by: [`hlMvAnOtcRoundTripAcrossAPrintPaysOutNoMoreThanItTook`](../../specs/MetaVifi/MetaVifi_otc_round_trip/MetaVifi_otc_slice_round_trip_print.spec#L11) · [`hlMvAnOtcRoundTripAcrossAnyPrintPaysOutNoMoreThanItTook`](../../specs/MetaVifi/MetaVifi_otc_round_trip/MetaVifi_otc_slice_round_trip_any_print.spec#L11) |
| [3166](#metavifi-3166) | a mint below par prices every dollar at the old rate, also the ones past the redemption supply.<br>Caught by: [`hlMvOnTheMintLegsSliceAMintFromBelowTheOracleRateEndsPastItOnlyByRounding`](../../specs/MetaVifi/MetaVifi_math/MetaVifi_mint_legs_slice_rate_by_roundings.spec#L25) |
| [3167](#metavifi-3167) | lambda reads the supply ratio upside down, so a mint below the oracle rate issues almost no redemption.<br>Caught by: [`hlMvOnTheMintLegsSliceAMintFromBelowTheOracleRateEndsPastItOnlyByRounding`](../../specs/MetaVifi/MetaVifi_math/MetaVifi_mint_legs_slice_rate_by_roundings.spec#L25) |
| [3175](#metavifi-3175) | the desk forgets its highest street price at once, so a price lifted a day ago no longer shuts its buying.<br>Caught by: [`rcMvTheDeskBuysNothingOfASaleADayAfterOneCallersTrades`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_otc_price_lift_exit_point.spec#L32) |
| [3186](#metavifi-3186) | a write-down leaves the venue's watermark where it was before the call. The prover's example starts from a venue no listing can create; the break is shown on exact integers from a real start by two independent calculations.<br>Caught by: [`hlMvAWriteDownSetsTheVenuesWatermarkToTheWrittenValue`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venues_issue_restatements.spec#L36) |

## MetaVifi #1848

a registration refuses an id that is not yet registered, so no currency can ever be registered on a free id.

- **Mutant:** [`1848.sol`](1848.sol)
- **Caught by:** [`rcMvTheCoreCanRegisterACurrencyOnTheFreeId`](../../specs/MetaVifi/MetaVifi_genesis/MetaVifi_currency_genesis_reachability.spec#L27)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 1848`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_genesis/currency_genesis_reachability.conf --rule rcMvTheCoreCanRegisterACurrencyOnTheFreeId`

```diff
--- a/src/lib/AirlockLib.sol
+++ b/src/lib/AirlockLib.sol
@@ -71,7 +71,7 @@
     ) external returns (uint256 newAU) {
         // The inverse of CoreLib.currency(id): re-registering would orphan the first entry's pools and list
         // id twice in currencyIds, which navL() would then double-count.
-        if (address(currencies[p.id].ft) != address(0)) revert Errors.Core__CurrencyExists(p.id);
+        if (address(currencies[p.id].ft) == address(0)) revert Errors.Core__CurrencyExists(p.id); // MUTATION: a free id refused
         // Terminated entries stay in currencyIds for their claims, so only the live ones count against the cap.
         if (_liveCurrencies(currencies, currencyIds) >= MAX_LIVE_CURRENCIES) {
             revert Errors.Core__LiveCurrencyLimitReached(MAX_LIVE_CURRENCIES);
```

## MetaVifi #2098

an excess-headroom conversion is refused while the protocol or that currency is paused.

- **Mutant:** [`2098.sol`](2098.sol)
- **Caught by:** [`rcMvConvertExcessHeadroomRunsWhilePaused`](../../specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_reachability.spec#L28)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2098`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_access_and_reach/reachability_convert_excess_headroom_paused.conf --rule rcMvConvertExcessHeadroomRunsWhilePaused`

```diff
--- a/src/MetaVifi.sol
+++ b/src/MetaVifi.sol
@@ -749,7 +749,7 @@
     }
 
     /// @inheritdoc IAirlock
-    function convertExcessHeadroom(bytes32 id) external nonReentrant notTerminated(id) returns (uint256 e) {
+    function convertExcessHeadroom(bytes32 id) external nonReentrant notTerminated(id) whenNotPaused(id) returns (uint256 e) { // MUTATION: the conversion refused during a pause
         return AirlockLib.convertExcessHeadroom(_currency(id), rrMax);
     }
 
```

## MetaVifi #2208

a float draw is capped by the whole float, not by the float the unbooked loss leaves.

- **Mutant:** [`2208.sol`](2208.sol)
- **Caught by:** [`hlMvADrawPastTheFloatALossAboveTheDustLeavesIsRefused`](../../specs/MetaVifi/MetaVifi_high_level_float/MetaVifi_high_level_float_draw_dust.spec#L10)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2208`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_high_level_float/high_level_float_draw_dust_free_delivery.conf --rule hlMvADrawPastTheFloatALossAboveTheDustLeavesIsRefused`

```diff
--- a/src/lib/WaterfallLib.sol
+++ b/src/lib/WaterfallLib.sol
@@ -306,7 +306,7 @@
         (uint256 residual,) = _impairmentResidual(
             currencies, currencyIds, ctx.aU - ctx.aResU, ctx.tU + ctx.aResU, ctx.usdc, ayc, aycMarked
         );
-        uint256 max = residual >= ctx.aU ? 0 : ctx.aU - residual;
+        uint256 max = ctx.aU; // MUTATION: the draw capped by the whole float
         uint256 tolerated = amount > max && residual <= AYC_ROUNDING_DUST && amount <= ctx.aU ? amount - max : 0;
         if (amount > max && tolerated == 0) revert Errors.Core__DrawExceedsMax(amount, max);
 
```

## MetaVifi #2265

the defend gate's Curator test is negated, so a Curator takes the Allocator's capped path.

- **Mutant:** [`2265.sol`](2265.sol)
- **Caught by:** [`rcMvACuratorsDefendCanPassTheAllocatorsCap`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level.spec#L202)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2265`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_high_level/high_level_curator_defend_unspent_cap.conf --rule rcMvACuratorsDefendCanPassTheAllocatorsCap`

```diff
--- a/src/MetaVifi.sol
+++ b/src/MetaVifi.sol
@@ -326,7 +326,7 @@
     /// @dev Not view: the Allocator branch charges the cap before the function's own effects. It resolves the
     /// entry with _currency first, so an unknown id reverts Core__UnknownCurrency rather than Core__DefendCapExceeded
     function _onlyAllocatorWithinCapOrCurator(bytes32 id, uint256 amount) internal {
-        if (IVifiGovernance(i_governance).isCurator(msg.sender)) return;
+        if (!IVifiGovernance(i_governance).isCurator(msg.sender)) return; // MUTATION: the Curator test negated
         _onlyGovernance();
         _chargeAllocatorDefendBudget(id, _currency(id), amount);
     }
```

## MetaVifi #2362

the conversion refuses an escrow above its cap instead of one within it, so no excess ever reaches the hub.

- **Mutant:** [`2362.sol`](2362.sol)
- **Caught by:** [`rcMvAnyCallerCanConvertExcessOverANonzeroCap`](../../specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_reachability.spec#L45)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2362`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_access_and_reach/reachability_convert_excess_headroom_any_caller.conf --rule rcMvAnyCallerCanConvertExcessOverANonzeroCap`

```diff
--- a/src/lib/AirlockLib.sol
+++ b/src/lib/AirlockLib.sol
@@ -352,7 +352,7 @@
     function convertExcessHeadroom(DataTypes.Currency storage c, uint256 rrMax) external returns (uint256 e) {
         uint256 sR = c.rt.totalSupply() / USDC_TO_WAD;
         uint256 retained = Math.mulDiv(rrMax, sR, 1e18, Math.Rounding.Ceil); // the escrow the cap keeps
-        if (c.sU <= retained) revert Errors.Core__HeadroomWithinCap(CoreLib.rr(c), rrMax);
+        if (c.sU > retained) revert Errors.Core__HeadroomWithinCap(CoreLib.rr(c), rrMax); // MUTATION: the within-cap test inverted
 
         e = c.sU - retained; // the excess over the cap
         c.sU -= e;
```

## MetaVifi #2364

an enforced termination reports the close without reading the clock, so every keeper call terminates the currency.

- **Mutant:** [`2364.sol`](2364.sol)
- **Caught by:** [`rcMvAnEnforcedTerminationCanReturnOnAnotherReport`](../../specs/MetaVifi/MetaVifi_termination/MetaVifi_mark_termination_enforce_close_report_reach.spec#L20)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2364`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_termination/mark_termination_enforce_no_close.conf --rule rcMvAnEnforcedTerminationCanReturnOnAnotherReport`

```diff
--- a/src/MetaVifi.sol
+++ b/src/MetaVifi.sol
@@ -955,7 +955,7 @@
         onlyKeeper
         returns (DataTypes.ThetaOutcome outcome, uint256 vaultTake)
     {
-        outcome = _syncTheta(id);
+        outcome = DataTypes.ThetaOutcome.Closed; // MUTATION: the clock not read, the close reported
         if (outcome == DataTypes.ThetaOutcome.Closed) vaultTake = _runTermination(id);
     }
 
```

## MetaVifi #2517

only the keeper can convert a currency's excess headroom: the conversion gains a role check.

- **Mutant:** [`2517.sol`](2517.sol)
- **Caught by:** [`rcMvAnyCallerCanConvertExcessOverANonzeroCap`](../../specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_reachability.spec#L45)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2517`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_access_and_reach/reachability_convert_excess_headroom_any_caller.conf --rule rcMvAnyCallerCanConvertExcessOverANonzeroCap`

```diff
--- a/src/MetaVifi.sol
+++ b/src/MetaVifi.sol
@@ -750,7 +750,7 @@
 
     /// @inheritdoc IAirlock
     function convertExcessHeadroom(bytes32 id) external nonReentrant notTerminated(id) returns (uint256 e) {
-        return AirlockLib.convertExcessHeadroom(_currency(id), rrMax);
+        require(msg.sender == keeper); return AirlockLib.convertExcessHeadroom(_currency(id), rrMax); // MUTATION: gated
     }
 
     /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
```

## MetaVifi #2611

a rent claim is paid in full from the Beta book, up to what it holds, instead of its share over the Beta book and the written-off rent, so whoever claims first bears none of the write-off.

- **Mutant:** [`2611.sol`](2611.sol)
- **Caught by:** [`hlMsRentClaimPaysTheClaimableRentProRataToTheRentBook`](../../specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_rent_pro_rata.spec#L31)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2611`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi_LinkedssAMMHook/properties_rent_after_loss.conf --rule hlMsRentClaimPaysTheClaimableRentProRataToTheRentBook`

```diff
--- a/src/lib/TerminationLib.sol
+++ b/src/lib/TerminationLib.sol
@@ -54,7 +54,7 @@
         uint256 claim = IssAMMHook(address(c.ssammKey.hooks)).settleRent(holder);
         uint256 owed = c.bU + c.bLossU;
         if (claim > owed) claim = owed;
-        usdcOut = owed == 0 ? 0 : Math.mulDiv(claim, c.bU, owed);
+        usdcOut = claim <= c.bU ? claim : c.bU; // MUTATION: a rent claim is paid in full from the Beta book, up to what it holds, instead of its share over the Beta book and the written-off rent
         c.bLossU -= claim - usdcOut;
         c.bU -= usdcOut;
 
```

## MetaVifi #2651

setOtcPrices loses its governance gate, so any caller moves the OTC door prices. The prover's example starts where the code cannot be; the break is shown on exact integers from a real start by two independent calculations.

- **Mutant:** [`2651.sol`](2651.sol)
- **Caught by:** [`acMvOnlyTheGovernanceMovesTheOtcPremiumLimit`](../../specs/MetaVifi/MetaVifi_access_and_reach/MetaVifi_access_control.spec#L92)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2651`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_access_and_reach/access_control.conf --rule acMvOnlyTheGovernanceMovesTheOtcPremiumLimit`

```diff
--- a/src/MetaVifi.sol
+++ b/src/MetaVifi.sol
@@ -758,7 +758,7 @@
     /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
 
     /// @inheritdoc IOTCDesk
-    function setOtcPrices(bytes32 ccy, uint256 pFwd, uint256 pRev) external notTerminated(ccy) onlyGovernance {
+    function setOtcPrices(bytes32 ccy, uint256 pFwd, uint256 pRev) external notTerminated(ccy) { // MUTATION: no governance gate
         OtcLib.setPrices(otcOf, currencies, poolManager, ccy, pFwd, pRev);
     }
 
```

## MetaVifi #2683

a vault draw past the ceiling is let through for a loss of any size, not only for the rounding dust, so a draw past the float a real loss leaves goes through.

- **Mutant:** [`2683.sol`](2683.sol)
- **Caught by:** [`hlMvADrawPastTheFloatALossAboveTheDustLeavesIsRefused`](../../specs/MetaVifi/MetaVifi_high_level_float/MetaVifi_high_level_float_draw_dust.spec#L10)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2683`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_high_level_float/high_level_float_draw_dust_free_delivery.conf --rule hlMvADrawPastTheFloatALossAboveTheDustLeavesIsRefused`

```diff
--- a/src/lib/WaterfallLib.sol
+++ b/src/lib/WaterfallLib.sol
@@ -307,7 +307,7 @@
             currencies, currencyIds, ctx.aU - ctx.aResU, ctx.tU + ctx.aResU, ctx.usdc, ayc, aycMarked
         );
         uint256 max = residual >= ctx.aU ? 0 : ctx.aU - residual;
-        uint256 tolerated = amount > max && residual <= AYC_ROUNDING_DUST && amount <= ctx.aU ? amount - max : 0;
+        uint256 tolerated = amount > max && amount <= ctx.aU ? amount - max : 0; // MUTATION: a loss of any size tolerated
         if (amount > max && tolerated == 0) revert Errors.Core__DrawExceedsMax(amount, max);
 
         newAU = ctx.aU - amount;
```

## MetaVifi #2842

the vault's float draw and its interface line take ether, so a draw carrying ether goes through.

- **Mutant:** [`2842.sol`](2842.sol) and its second file [`2842.companion.sol`](2842.companion.sol)
- Two-edit mutant: one fault, written in two places of the code
- **Caught by:** [`rvMvDrawFloatRefusesACallWithEther`](../../specs/MetaVifi/MetaVifi_raise/MetaVifi_capacity_draw.spec#L57)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2842`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_raise/capacity_draw.conf --rule rvMvDrawFloatRefusesACallWithEther`

```diff
--- a/src/MetaVifi.sol
+++ b/src/MetaVifi.sol
@@ -603,7 +603,7 @@
 
     /// @inheritdoc ICustodian
     /// @dev The payout runs in WaterfallLib.drawFloat, which returns the new float and reservation
-    function drawFloat(uint256 amount) external nonReentrant onlyVault returns (uint256 delivered) {
+    function drawFloat(uint256 amount) external payable nonReentrant onlyVault returns (uint256 delivered) { // MUTATION: payable
         (delivered, aU, aResU) = WaterfallLib.drawFloat(currencies, currencyIds, ayc, aycMarked, _coreContext(), amount);
     }
 
--- a/src/interfaces/core/ICustodian.sol
+++ b/src/interfaces/core/ICustodian.sol
@@ -37,7 +37,7 @@
     /// the call reverts as a whole if the gas left is below what that venue's capped calls can use
     /// @param amount The USDC to pay, in USDC 6 dp
     /// @return delivered The USDC sent, after any unabsorbed rounding or tolerated residue
-    function drawFloat(uint256 amount) external returns (uint256 delivered);
+    function drawFloat(uint256 amount) external payable returns (uint256 delivered); // MUTATION: payable, the pair of MetaVifi 2842
 
     /// @notice Holds back up to ceiling of the float for the vault's fulfilled redemptions
     /// @dev Vault only. Reserves less rather than reverting when the float is short
```

## MetaVifi #2871

a venue loss the free float covers is not taken from the float, so the books pay it. The prover's example starts where the code refuses the claim; the break is shown on exact integers from a fully backed start by two independent calculations. The run was on MV-VT-08a's first text, of 23.12; its bound at the failing call, claimRent, is unchanged since, and only writeDown got a new one.

- **Mutant:** [`2871.sol`](2871.sol)
- **Caught by:** [`vtMvLiveFeeBookFallsOutsideTheMarkAtMostByTheVenueLossPastTheFloat`](../../specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_venue_loss_restatements.spec#L13)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2871`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_venue_loss.conf --rule vtMvLiveFeeBookFallsOutsideTheMarkAtMostByTheVenueLossPastTheFloat`

```diff
--- a/src/MetaVifi.sol
+++ b/src/MetaVifi.sol
@@ -1025,7 +1025,7 @@
     function _bookFriction(uint256 friction) internal {
         if (friction == 0) return;
         uint256 free = _freeFloat();
-        uint256 fromFloat = friction < free ? friction : free;
+        uint256 fromFloat = friction < free ? 0 : free; // MUTATION: a covered loss skips the float
         aU -= fromFloat;
         uint256 rest = friction - fromFloat;
         if (rest != 0 && WaterfallLib.absorbFriction(currencies, currencyIds, rest) != 0) {
```

## MetaVifi #2880

the float pays its part of a venue loss and the books are charged the whole loss as well.

- **Mutant:** [`2880.sol`](2880.sol)
- **Caught by:** [`hlMvARentClaimTakesFromTheOtherBooksAtMostTheVenueLossPastTheFloat`](../../specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_fiat_claim_books_venue_loss_restatements.spec#L12)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2880`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_fiat_claim_books_venue_loss.conf --rule hlMvARentClaimTakesFromTheOtherBooksAtMostTheVenueLossPastTheFloat`

```diff
--- a/src/MetaVifi.sol
+++ b/src/MetaVifi.sol
@@ -1027,7 +1027,7 @@
         uint256 free = _freeFloat();
         uint256 fromFloat = friction < free ? friction : free;
         aU -= fromFloat;
-        uint256 rest = friction - fromFloat;
+        uint256 rest = friction; // MUTATION: the books pay the covered part too
         if (rest != 0 && WaterfallLib.absorbFriction(currencies, currencyIds, rest) != 0) {
             revert Errors.Core__FrictionExceedsFloat(friction, free);
         }
```

## MetaVifi #2894

a write-down no longer sets the venue's watermark, so the watermark keeps what the loss branch left.

- **Mutant:** [`2894.sol`](2894.sol)
- **Caught by:** [`hlMvAWriteDownSetsTheVenuesWatermarkToTheWrittenValue`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venues_issue_restatements.spec#L36)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2894`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_venues/venues_write_down_value_raise_stand_in.conf --rule hlMvAWriteDownSetsTheVenuesWatermarkToTheWrittenValue`

```diff
--- a/src/lib/WaterfallLib.sol
+++ b/src/lib/WaterfallLib.sol
@@ -145,7 +145,7 @@
         (newAU, shortfall, booked) = _markLoss(currencies, currencyIds, aycMarked, ctx);
         // A write-down states what the venue is worth, so the watermark moves to w whatever absorbed the fall. A
         // shortfall escalates into the raise, which reads the venue at w.
-        aycMarked[venue] = w;
+        // MUTATION: the write of the written value to the watermark dropped
         emit IAYCRegistry.AdapterWrittenDown(venue, w, booked, evidence);
     }
 
```

## MetaVifi #2895

a write-down no longer checks that the venue is listed.

- **Mutant:** [`2895.sol`](2895.sol)
- **Caught by:** [`rvMvAWriteDownRefusesAVenueOffTheList`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venues_issue_restatements.spec#L48)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2895`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_venues/venues_write_down_checks_raise_stand_in.conf --rule rvMvAWriteDownRefusesAVenueOffTheList`

```diff
--- a/src/lib/AycLib.sol
+++ b/src/lib/AycLib.sol
@@ -751,7 +751,7 @@
         address venue,
         uint256 w
     ) external view returns (uint256 total) {
-        require(registry.listed[venue], Errors.AYC__NotListed(venue));
+        // MUTATION: the check that the venue is listed dropped
         uint256 watermark = marked[venue];
         require(w < watermark, Errors.AYC__WriteDownNotBelowWatermark(venue, w, watermark));
         uint256 since = registry.silentSince[venue];
```

## MetaVifi #2896

a write-down accepts a value equal to the venue's watermark.

- **Mutant:** [`2896.sol`](2896.sol)
- **Caught by:** [`rvMvAWriteDownRefusesAValueNotBelowTheWatermark`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venues_issue_restatements.spec#L59)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2896`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_venues/venues_write_down_raise_stand_in.conf --rule rvMvAWriteDownRefusesAValueNotBelowTheWatermark`

```diff
--- a/src/lib/AycLib.sol
+++ b/src/lib/AycLib.sol
@@ -753,7 +753,7 @@
     ) external view returns (uint256 total) {
         require(registry.listed[venue], Errors.AYC__NotListed(venue));
         uint256 watermark = marked[venue];
-        require(w < watermark, Errors.AYC__WriteDownNotBelowWatermark(venue, w, watermark));
+        require(w <= watermark, Errors.AYC__WriteDownNotBelowWatermark(venue, w, watermark)); // MUTATION: the watermark itself accepted
         uint256 since = registry.silentSince[venue];
         require(since != 0, Errors.AYC__SilenceNotMarked(venue));
         uint256 opensAt = since + registry.params[venue].freezeWindow - WRITE_DOWN_LEAD;
```

## MetaVifi #2897

a write-down no longer needs a silence that a mark has stamped.

- **Mutant:** [`2897.sol`](2897.sol)
- **Caught by:** [`rvMvAWriteDownRefusesAVenueNoMarkFoundSilent`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venues_issue_restatements.spec#L70)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2897`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_venues/venues_write_down_checks_raise_stand_in.conf --rule rvMvAWriteDownRefusesAVenueNoMarkFoundSilent`

```diff
--- a/src/lib/AycLib.sol
+++ b/src/lib/AycLib.sol
@@ -755,7 +755,7 @@
         uint256 watermark = marked[venue];
         require(w < watermark, Errors.AYC__WriteDownNotBelowWatermark(venue, w, watermark));
         uint256 since = registry.silentSince[venue];
-        require(since != 0, Errors.AYC__SilenceNotMarked(venue));
+        // MUTATION: the check that a mark stamped the silence dropped
         uint256 opensAt = since + registry.params[venue].freezeWindow - WRITE_DOWN_LEAD;
         require(block.timestamp >= opensAt, Errors.AYC__FreezeNotOver(venue, opensAt));
         _requireGas(_gasTotals(registry, address(0), 0, 0, AYC_NONE_DOUBLED).mark);
```

## MetaVifi #2898

a write-down no longer waits until the freeze window is within a day of its end.

- **Mutant:** [`2898.sol`](2898.sol)
- **Caught by:** [`rvMvAWriteDownRefusesBeforeTheFreezeWindowNearsItsEnd`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venues_issue_restatements.spec#L81)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2898`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_venues/venues_write_down_checks_raise_stand_in.conf --rule rvMvAWriteDownRefusesBeforeTheFreezeWindowNearsItsEnd`

```diff
--- a/src/lib/AycLib.sol
+++ b/src/lib/AycLib.sol
@@ -757,7 +757,7 @@
         uint256 since = registry.silentSince[venue];
         require(since != 0, Errors.AYC__SilenceNotMarked(venue));
         uint256 opensAt = since + registry.params[venue].freezeWindow - WRITE_DOWN_LEAD;
-        require(block.timestamp >= opensAt, Errors.AYC__FreezeNotOver(venue, opensAt));
+        // MUTATION: the wait for the freeze window dropped
         _requireGas(_gasTotals(registry, address(0), 0, 0, AYC_NONE_DOUBLED).mark);
         uint256 n = registry.venues.length;
         for (uint256 i = 0; i < n; i++) {
```

## MetaVifi #2899

a write-down no longer refuses a venue whose own read is trusted now. The prover's example starts where the code cannot be; the break is shown on exact integers from a real start by two independent calculations.

- **Mutant:** [`2899.sol`](2899.sol)
- **Caught by:** [`rvMvAWriteDownRefusesAVenueWhoseReadIsTrusted`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venues_issue_restatements.spec#L94)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2899`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_venues/venues_write_down_trusted_read_raise_stand_in.conf --rule rvMvAWriteDownRefusesAVenueWhoseReadIsTrusted`

```diff
--- a/src/lib/AycLib.sol
+++ b/src/lib/AycLib.sol
@@ -767,7 +767,7 @@
                 total += live;
                 continue;
             }
-            require(!trusted, Errors.AYC__VenueNotSilent(venue));
+            // MUTATION: the check that the venue's own read is not trusted dropped
             total += w;
         }
     }
```

## MetaVifi #2900

the gain one mark may book counts the whole time since the last mark, no longer at most a week.

- **Mutant:** [`2900.sol`](2900.sol)
- **Caught by:** [`hlMvAMarkBooksAtMostAWeekAtTheTopGainRateOnTheLargerBase`](../../specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_yield_and_loss_issue_restatements.spec#L16)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2900`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_yield_and_loss/yield_and_loss_issue_restatements_credit.conf --rule hlMvAMarkBooksAtMostAWeekAtTheTopGainRateOnTheLargerBase`

```diff
--- a/src/lib/AycLib.sol
+++ b/src/lib/AycLib.sol
@@ -947,7 +947,7 @@
     {
         (bool answered, uint256 principal) = readWord(venue, BaseAYCAdapter(venue).principal.selector, readGas);
         uint256 base = answered ? Math.max(watermark, principal) : watermark;
-        return Math.mulDiv(base, rateBps * Math.min(elapsed, AYC_GAIN_ELAPSED_CAP), AYC_GAIN_BPS * AYC_GAIN_YEAR);
+        return Math.mulDiv(base, rateBps * elapsed, AYC_GAIN_BPS * AYC_GAIN_YEAR); // MUTATION: the week cap on elapsed dropped
     }
 
     /// @dev The library's own namespace. Internal, so the other libraries that book against the same per-venue
```

## MetaVifi #2911

a raise cuts a closed currency's escrow and does not record what it cut. The prover's example starts where the code cannot be; the break is shown on exact integers from a real start by two independent calculations.

- **Mutant:** [`2911.sol`](2911.sol)
- **Caught by:** [`vtMvClosedEscrowWithItsCutFallsOnlyByAFiatClaim`](../../specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_raise_cut.spec#L13)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2911`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_termination_valid_state/mark_termination_variable_transitions_raise_cut.conf --rule vtMvClosedEscrowWithItsCutFallsOnlyByAFiatClaim`

```diff
--- a/src/lib/TerminationLib.sol
+++ b/src/lib/TerminationLib.sol
@@ -412,7 +412,7 @@
             uint256 take = Math.min(Math.mulDiv(cut, c.sU, fiat, Math.Rounding.Ceil), remaining);
             if (take == 0) continue;
             c.sU -= take;
-            c.sLossU += take;
+            c.sLossU += 0; // MUTATION: the cut claims are not recorded
             remaining -= take;
             emit IRealizer.ClaimsWrittenDown(currencyIds[i], take);
         }
```

## MetaVifi #2938

the square root in the exit size counts one of its three sides once instead of twice.

- **Mutant:** [`2938.sol`](2938.sol)
- **Caught by:** [`exitMathOptimalRAtTheGenesisBooksIsTheCodesSize`](../../specs/MetaVifi/MetaVifi_math_exit/MetaVifi_exitmath_genesis_exit_point_lemma.spec#L8)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2938`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_math_exit/exitmath_genesis_exit_point_lemma.conf --rule exitMathOptimalRAtTheGenesisBooksIsTheCodesSize`

```diff
--- a/src/math/ExitMath.sol
+++ b/src/math/ExitMath.sol
@@ -74,7 +74,7 @@
         uint256 y = _shiftUp(y18, shift);
         uint256 a = _shiftUp(a18, shift);
         uint256 diff = e > a ? e - a : a - e;
-        uint256 d = diff * diff + y * (y + 2 * e + 2 * a);
+        uint256 d = diff * diff + y * (y + 2 * e + a); // MUTATION: the escrow side counts once
         sum = e + y + a + Math.sqrt(d, Math.Rounding.Ceil);
     }
 
```

## MetaVifi #2939

the desk's reverse fill buys at the oracle's mint rate, not at the pool's higher price.

- **Mutant:** [`2939.sol`](2939.sol)
- **Caught by:** [`hlMvAWholeReverseFillPaysAtMostWhatAnExpansionChargesAtOnePoint`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_otc_whole_fill_point.spec#L31) · [`rcMvTheDeskCanTakeAWholeContractionAtOnePoint`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_otc_whole_fill_point.spec#L66)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2939`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_high_level/high_level_otc_whole_fill_point.conf --rule hlMvAWholeReverseFillPaysAtMostWhatAnExpansionChargesAtOnePoint rcMvTheDeskCanTakeAWholeContractionAtOnePoint`

```diff
--- a/certora/munged/lib/OtcLib.sol
+++ b/certora/munged/lib/OtcLib.sol
@@ -514,7 +514,7 @@
                 Math.mulDiv(markEff(ob.w.mark, ob.w.markTime, c.gamma), 1e18 - c.gamma, 1e18, Math.Rounding.Ceil);
             if (sBlock < floor) return 0;
             // The vault buys the fiat at the higher of the block and live prices.
-            return sBlock > ob.sLive ? sBlock : ob.sLive;
+            return rate; // MUTATION: the reverse fill pays at the mint rate
         }
         // The vault sells the fiat at the lowest of the block price, the live price and the mint price.
         p = sBlock < ob.sLive ? sBlock : ob.sLive;
```

## MetaVifi #2940

the desk's forward fill adds the fee to the dollars it prices instead of taking it off.

- **Mutant:** [`2940.sol`](2940.sol)
- **Caught by:** [`hlMvAWholeForwardFillGivesNoMoreFtThanTheExitMarkAtOnePoint`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_otc_whole_fill_point.spec#L48) · [`rcMvTheDeskCanTakeAWholeExpansionAtOnePoint`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_otc_whole_fill_point.spec#L79)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2940`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_high_level/high_level_otc_whole_fill_point.conf --rule hlMvAWholeForwardFillGivesNoMoreFtThanTheExitMarkAtOnePoint rcMvTheDeskCanTakeAWholeExpansionAtOnePoint`

```diff
--- a/certora/munged/lib/OtcLib.sol
+++ b/certora/munged/lib/OtcLib.sol
@@ -320,7 +320,7 @@
     ) private {
         f.fee = Math.mulDiv(f.filled, c.gamma, 1e18, Math.Rounding.Ceil);
         (f.alphaShare, f.betaShare, f.liveShares) = CoreLib.splitFee(c, f.fee);
-        f.ftOut = Math.mulDiv((f.filled - f.fee) * USDC_TO_WAD, f.p, 1e18);
+        f.ftOut = Math.mulDiv((f.filled + f.fee) * USDC_TO_WAD, f.p, 1e18); // MUTATION: the fee is added, not taken
 
         uint256 supplyBefore = c.ft.totalSupply();
         c.hU += f.filled - f.fee;
```

## MetaVifi #2946

an expansion's mint charges its fee twice, so less of the caller's USDC mints.

- **Mutant:** [`2946.sol`](2946.sol)
- **Caught by:** [`rcMvTheDeskCanPartlyFillAnExpansionAtOnePoint`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_otc_opening_price_point.spec#L47) · [`rcMvAnExpansionWithTheDeskShutGivesTheVarqLegsFtAtOnePoint`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_otc_opening_price_point.spec#L61)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2946`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_high_level/high_level_otc_opening_price_point.conf --rule rcMvTheDeskCanPartlyFillAnExpansionAtOnePoint rcMvAnExpansionWithTheDeskShutGivesTheVarqLegsFtAtOnePoint`

```diff
--- a/src/lib/MintLib.sol
+++ b/src/lib/MintLib.sol
@@ -103,7 +103,7 @@
         uint256 usdcIn
     ) internal returns (uint256 ftOut, uint256 rtOut, DataTypes.Currency storage c) {
         c = CoreLib.currency(currencies, id);
-        uint256 fee = Math.mulDiv(usdcIn, c.gamma, 1e18, Math.Rounding.Ceil); // on the gross input, rounded up
+        uint256 fee = Math.mulDiv(usdcIn, 2 * c.gamma, 1e18, Math.Rounding.Ceil); // MUTATION: the mint takes the fee twice
         (uint256 alphaShare, uint256 betaShare, uint256 liveShares) = CoreLib.splitFee(c, fee);
 
         c.qU += alphaShare; // the vault's share
```

## MetaVifi #2952

a closed venue retires with any watermark, no longer at most the rounding reserve.

- **Mutant:** [`2952.sol`](2952.sol)
- **Caught by:** [`hlMvTwoRetiredVenuesTakeAtMostThreeUnitsPastTheReserve`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_delist_two_retirements_dust.spec#L13)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2952`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_venues/venue_delist_two_retirements_dust.conf --rule hlMvTwoRetiredVenuesTakeAtMostThreeUnitsPastTheReserve`

```diff
--- a/src/lib/AycLib.sol
+++ b/src/lib/AycLib.sol
@@ -324,7 +324,7 @@
         // of unbooked loss may remain, which the reserve already covers, and the row retires with the basis.
         bool retiring = principal != 0;
         require(
-            live == 0 && (retiring ? registry.closed[venue] && watermark <= registry.roundingReserve : watermark == 0),
+            live == 0 && (retiring ? registry.closed[venue] : watermark == 0), // MUTATION: any watermark retires
             Errors.AYC__VenueNotEmpty(venue, principal, watermark, live)
         );
         // The row is deleted below, so the cap the sweep is held to is read first.
```

## MetaVifi #2954

after a venue refuses a part, the core asks it for the same part again, not for its whole value.

- **Mutant:** [`2954.sol`](2954.sol)
- **Caught by:** [`rvMvAPayoutRefusedInPartIsPaidFromTheVenuesWholeValue`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_pocket_whole_value.spec#L16) · [`rcMvAPayoutCanCompleteAfterTheFirstVenueRefusesAPart`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_pocket_whole_value.spec#L35)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2954`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_venues/venue_slice_fund_pocket_whole_value.conf --rule rvMvAPayoutRefusedInPartIsPaidFromTheVenuesWholeValue rcMvAPayoutCanCompleteAfterTheFirstVenueRefusesAPart`

```diff
--- a/src/lib/AycLib.sol
+++ b/src/lib/AycLib.sol
@@ -526,7 +526,7 @@
         // A coarse venue cannot pay a part within the bound. Asking for its whole counted
         // value empties the position and consumes exactly that value, so the pull pays no
         // friction. Value above the gain ceiling stays in the venue until it is delisted and swept.
-        (ok, consumed, failure) = _pull(venue, live, registry.params[venue].writeGas);
+        (ok, consumed, failure) = _pull(venue, pull, registry.params[venue].writeGas); // MUTATION: the refused part is asked again
         if (!ok) return AttemptState(0, true, false, failure);
         _settlePull(registry, marked, venue, consumed, live);
         return AttemptState(0, true, true, "");
```

## MetaVifi #2959

a payout funded by two venues returns only the loss of the last one.

- **Mutant:** [`2959.sol`](2959.sol)
- **Caught by:** [`utMvAPayoutsFundingCoversTheAmountAndReturnsWhatItsPullsLost`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_charge.spec#L43)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2959`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_venues/venue_slice_fund_charge.conf --rule utMvAPayoutsFundingCoversTheAmountAndReturnsWhatItsPullsLost`

```diff
--- a/src/lib/AycLib.sol
+++ b/src/lib/AycLib.sol
@@ -455,7 +455,7 @@
                 if (refusedAt == n) refusedAt = i;
                 continue;
             }
-            friction += attempt.friction;
+            friction = attempt.friction; // MUTATION: only the last venue's loss is returned
             if (refusedAt != n) paidAfterRefusal = true;
             idle = usdc.balanceOf(address(this));
             if (idle >= amount) return friction;
```

## MetaVifi #2960

a payout's venue funding always answers that nothing was lost.

- **Mutant:** [`2960.sol`](2960.sol)
- **Caught by:** [`utMvAPayoutsFundingCoversTheAmountAndReturnsWhatItsPullsLost`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_charge.spec#L43) · [`rcMvAPayoutsFundingCanBeCharged`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice_fund_charge.spec#L56)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2960`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_venues/venue_slice_fund_charge.conf --rule utMvAPayoutsFundingCoversTheAmountAndReturnsWhatItsPullsLost rcMvAPayoutsFundingCanBeCharged`

```diff
--- a/src/lib/AycLib.sol
+++ b/src/lib/AycLib.sol
@@ -513,7 +513,7 @@
         if (ok) {
             _settlePull(registry, marked, venue, consumed, pull);
             uint256 friction;
-            if (consumed > pull) friction = consumed - pull;
+            // MUTATION: a pull never reports its loss
             return AttemptState(friction, true, true, "");
         }
         if (
```

## MetaVifi #2961

the square root in the exit size counts one of its three sides once instead of twice.

- **Mutant:** [`2961.sol`](2961.sol)
- **Caught by:** [`exitMathOptimalRAfterAPurchaseOf1000UsdcIsTheCodesSize`](../../specs/MetaVifi/MetaVifi_math_exit/MetaVifi_exitmath_round_trip_point_lemma.spec#L8)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2961`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_math_exit/exitmath_round_trip_point_lemma.conf --rule exitMathOptimalRAfterAPurchaseOf1000UsdcIsTheCodesSize`

```diff
--- a/src/math/ExitMath.sol
+++ b/src/math/ExitMath.sol
@@ -74,7 +74,7 @@
         uint256 y = _shiftUp(y18, shift);
         uint256 a = _shiftUp(a18, shift);
         uint256 diff = e > a ? e - a : a - e;
-        uint256 d = diff * diff + y * (y + 2 * e + 2 * a);
+        uint256 d = diff * diff + y * (y + 2 * e + a); // MUTATION: the escrow side counts once
         sum = e + y + a + Math.sqrt(d, Math.Rounding.Ceil);
     }
 
```

## MetaVifi #2963

the square root in the exit size counts one of its three sides once instead of twice.

- **Mutant:** [`2963.sol`](2963.sol)
- **Caught by:** [`exitMathOptimalRAfterAPurchaseOf50500UsdcIsTheCodesSize`](../../specs/MetaVifi/MetaVifi_math_exit/MetaVifi_exitmath_round_trip_fall_point_lemma.spec#L8)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2963`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_math_exit/exitmath_round_trip_fall_point_lemma.conf --rule exitMathOptimalRAfterAPurchaseOf50500UsdcIsTheCodesSize`

```diff
--- a/src/math/ExitMath.sol
+++ b/src/math/ExitMath.sol
@@ -74,7 +74,7 @@
         uint256 y = _shiftUp(y18, shift);
         uint256 a = _shiftUp(a18, shift);
         uint256 diff = e > a ? e - a : a - e;
-        uint256 d = diff * diff + y * (y + 2 * e + 2 * a);
+        uint256 d = diff * diff + y * (y + 2 * e + a); // MUTATION: the escrow side counts once
         sum = e + y + a + Math.sqrt(d, Math.Rounding.Ceil);
     }
 
```

## MetaVifi #2969

a venue whose withdrawal refuses stops the payout instead of being skipped.

- **Mutant:** [`2969.sol`](2969.sol)
- **Caught by:** [`rvMvFundSkipsAVenueThatRefusesToPay`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice.spec#L159)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2969`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_venues_payable/venue_slice_pending_bound.conf --rule rvMvFundSkipsAVenueThatRefusesToPay`

```diff
--- a/src/lib/AycLib.sol
+++ b/src/lib/AycLib.sol
@@ -453,7 +453,7 @@
             if (!attempt.paid) {
                 lastReason = attempt.reason;
                 if (refusedAt == n) refusedAt = i;
-                continue;
+                revert Errors.Core__VenueCannotPay(idle, amount, attempt.reason); // MUTATION: a refusing venue stops the payout
             }
             friction += attempt.friction;
             if (refusedAt != n) paidAfterRefusal = true;
```

## MetaVifi #2970

a mark walks one place past the end of the venue list, so every mark reverts.

- **Mutant:** [`2970.sol`](2970.sol)
- **Caught by:** [`rcMvAMarkWithOneVenueCanComplete`](../../specs/MetaVifi/MetaVifi_yield_and_loss/MetaVifi_yield_and_loss_issue_restatements.spec#L80)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2970`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_yield_and_loss/yield_and_loss_issue_restatements.conf --rule rcMvAMarkWithOneVenueCanComplete`

```diff
--- a/src/lib/WaterfallLib.sol
+++ b/src/lib/WaterfallLib.sol
@@ -84,7 +84,7 @@
         DataTypes.AycRegistry storage registry
     ) external returns (uint256 y, uint256 newAU, uint256 shortfall, uint256 backing) {
         (MarkContext memory ctx, MarkSnapshot memory snapshot) = _markContext(aycMarked, aU, tU, usdc, registry);
-        for (uint256 i = 0; i < registry.venues.length; i++) {
+        for (uint256 i = 0; i <= registry.venues.length; i++) { // MUTATION: the walk goes one venue past the list
             ctx.venue = registry.venues[i];
             ctx.readGas = registry.params[ctx.venue].readGas;
             if (!snapshot.readable[i]) {
```

## MetaVifi #2978

a payout its two venues leave short ends quietly, instead of being refused.

- **Mutant:** [`2978.sol`](2978.sol)
- **Caught by:** [`rvMvFundRefusesWhenTheSecondVenueHoldsLessThanItDelivers`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice.spec#L179) · [`rvMvFundRefusesWhenIdleAndTheSecondVenueFallShort`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice.spec#L196)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2978`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_venues/venue_slice.conf --rule rvMvFundRefusesWhenTheSecondVenueHoldsLessThanItDelivers rvMvFundRefusesWhenIdleAndTheSecondVenueFallShort`

```diff
--- a/src/lib/AycLib.sol
+++ b/src/lib/AycLib.sol
@@ -475,7 +475,7 @@
                 if (idle >= amount) return friction;
             }
         }
-        revert Errors.Core__VenueCannotPay(idle, amount, lastReason);
+        return friction; // MUTATION: a short payout ends without a refusal
     }
 
     /// @dev Reverts unless the gas left covers the capped calls fund can make on this venue: on the first ask its
```

## MetaVifi #2979

a payout checks a venue's first ask for the gas of one withdrawal, not of two.

- **Mutant:** [`2979.sol`](2979.sol)
- **Caught by:** [`rvMvFundRefusesWhenTheGasMissesAVenuesAsk`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venue_slice.spec#L211)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2979`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_venues/venue_slice.conf --rule rvMvFundRefusesWhenTheGasMissesAVenuesAsk`

```diff
--- a/src/lib/AycLib.sol
+++ b/src/lib/AycLib.sol
@@ -447,7 +447,7 @@
         uint256 refusedAt = n;
         bool paidAfterRefusal;
         for (uint256 i = 0; i < n; i++) {
-            _requireAsk(registry, registry.venues[i], true);
+            _requireAsk(registry, registry.venues[i], false); // MUTATION: the first ask needs only the gas of a retry
             AttemptState memory attempt = _tryVenue(registry, marked, registry.venues[i], amount - idle, true);
             if (!attempt.tried) continue;
             if (!attempt.paid) {
```

## MetaVifi #2997

a rent claim is taken from the escrow, not from the rent book.

- **Mutant:** [`2997.sol`](2997.sol)
- **Caught by:** [`vtMvClosedEscrowWithItsCutFallsOnlyByAFiatClaim`](../../specs/MetaVifi/MetaVifi_state_variable_transitions/MetaVifi_variable_transitions_raise_cut.spec#L13)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 2997`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_raise_cut_rent_claim_point.conf --rule vtMvClosedEscrowWithItsCutFallsOnlyByAFiatClaim`

```diff
--- a/src/lib/TerminationLib.sol
+++ b/src/lib/TerminationLib.sol
@@ -56,7 +56,7 @@
         if (claim > owed) claim = owed;
         usdcOut = owed == 0 ? 0 : Math.mulDiv(claim, c.bU, owed);
         c.bLossU -= claim - usdcOut;
-        c.bU -= usdcOut;
+        c.sU -= usdcOut; // MUTATION: the rent is taken from the escrow
 
         emit IRent.RentClaimed(id, holder, usdcOut);
     }
```

## MetaVifi #3099

the vault's liquidity report gives the larger of the payable float and the reservation as backing.

- **Mutant:** [`3099.sol`](3099.sol)
- **Caught by:** [`rcMvAManagerFeeCallCanStartWhileTheVaultRefusesItsRedeemers`](../../specs/MetaVifi/MetaVifi_reverts_redeemers_refused/MetaVifi_reverts_fee_call_while_redeemers_refused_reach.spec#L15)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 3099`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_reverts_redeemers_refused/reverts_fee_call_while_redeemers_refused_point.conf --rule rcMvAManagerFeeCallCanStartWhileTheVaultRefusesItsRedeemers`

```diff
--- a/src/MetaVifi.sol
+++ b/src/MetaVifi.sol
@@ -1087,7 +1087,7 @@
         (uint256 residual,) = _impairmentResidual();
         uint256 pricedResidual = residual > AYC_ROUNDING_DUST ? residual : 0;
         uint256 payableFloat = pricedResidual >= aU ? 0 : aU - pricedResidual;
-        backing = payableFloat < reserved ? payableFloat : reserved;
+        backing = payableFloat < reserved ? reserved : payableFloat; // MUTATION: the larger one is taken
         lossMarked = residual <= AYC_ROUNDING_DUST;
     }
 
```

## MetaVifi #3113

a venue that reports nothing payable is taken at its word and not asked.

- **Mutant:** [`3113.sol`](3113.sol)
- **Caught by:** [`rcMvTwoVenuesReportingZeroCanPayAPayoutInTwoSteps`](../../specs/MetaVifi/MetaVifi_venues_payable/MetaVifi_venue_slice_payable_fund_two_zero_reports_example.spec#L28)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 3113`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_venues_payable/venue_slice_payable_fund_two_zero_reports_example.conf --rule rcMvTwoVenuesReportingZeroCanPayAPayoutInTwoSteps`

```diff
--- a/src/lib/AycLib.sol
+++ b/src/lib/AycLib.sol
@@ -507,7 +507,7 @@
         // it can instead of the whole pull reverting. A reported zero or a failed read is
         // "unknown", not "illiquid": some venues misreport zero while a withdrawal succeeds.
         uint256 withdrawable = _withdrawableNow(venue, registry.params[venue].readGas);
-        if (withdrawable != 0) pull = Math.min(pull, withdrawable);
+        pull = Math.min(pull, withdrawable); // MUTATION: a zero report caps the pull too
         if (pull == 0) return AttemptState(0, false, false, "");
         (bool ok, uint256 consumed, bytes memory failure) = _pull(venue, pull, registry.params[venue].writeGas);
         if (ok) {
```

## MetaVifi #3144

a raise closes every live currency, also once the vault's claim covers the loss again.

- **Mutant:** [`3144.sol`](3144.sol)
- **Caught by:** [`hlMvAFirstLossAndItsClaimLeaveTheBooksTheSecondStartsFrom`](../../specs/MetaVifi/MetaVifi_raise/MetaVifi_raise_slice_first_loss_books.spec#L41) · [`rcMvAHolderCanClaimAfterAFirstLossClosesOneCurrency`](../../specs/MetaVifi/MetaVifi_raise/MetaVifi_raise_slice_first_loss_books.spec#L69)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 3144`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_raise/raise_slice_first_loss_books.conf --rule hlMvAFirstLossAndItsClaimLeaveTheBooksTheSecondStartsFrom rcMvAHolderCanClaimAfterAFirstLossClosesOneCurrency`

```diff
--- a/src/lib/TerminationLib.sol
+++ b/src/lib/TerminationLib.sol
@@ -547,7 +547,7 @@
         if (currencies[id].terminated) return;
 
         (uint256 residual, uint256 vaultClaim) = _impairmentResidual(currencies, currencyIds, ayc, aycMarked, ctx);
-        if (residual <= vaultClaim) return;
+        // MUTATION: the raise no longer stops once the claim covers the loss
 
         // The mark inside a forced close reports no loss past the claim: the raise reports once through Realized,
         // whatever the number of closes.
```

## MetaVifi #3151

a contraction refuses to run while the vault's drawable float is below its reservation.

- **Mutant:** [`3151.sol`](3151.sol)
- **Caught by:** [`rcMvAnExitCanBePaidWhileTheRedeemersWait`](../../specs/MetaVifi/MetaVifi_reverts_redeemers_refused/MetaVifi_reverts_contraction_while_redeemers_refused_point.spec#L68)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 3151`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_reverts_redeemers_refused/reverts_contraction_while_redeemers_refused_point.conf --rule rcMvAnExitCanBePaidWhileTheRedeemersWait`

```diff
--- a/src/MetaVifi.sol
+++ b/src/MetaVifi.sol
@@ -584,7 +584,7 @@
         whenNotPaused(id)
         returns (uint256 ftIn, uint256 usdcOut)
     {
-        (ftIn, usdcOut) = VARQLib.contraction(otcOf, rentPerShare, currencies, poolManager, id, amount, data);
+        require(maxDraw() >= aResU); (ftIn, usdcOut) = VARQLib.contraction(otcOf, rentPerShare, currencies, poolManager, id, amount, data); // MUTATION: waits while the float cannot cover the reservation
 
         _bookFriction(_makeDeliverable(usdcOut)); // idle first, the venue for the shortfall
         _payOut(usdc, recipient, usdcOut);
```

## MetaVifi #3152

a depth addition that has liquidity to add adds none, and its tokens stay parked.

- **Mutant:** [`3152.sol`](3152.sol)
- **Caught by:** [`rcMvADepthAdditionCanRefillADrainedPoolAtItsOldPrice`](../../specs/MetaVifi/MetaVifi_high_level_depth/MetaVifi_high_level_depth_addition_leftover_pool_point.spec#L55)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 3152`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_high_level_depth/high_level_depth_addition_leftover_pool_point.conf --rule rcMvADepthAdditionCanRefillADrainedPoolAtItsOldPrice`

```diff
--- a/src/lib/AirlockLib.sol
+++ b/src/lib/AirlockLib.sol
@@ -225,7 +225,7 @@
 
         (uint256 offer0, uint256 offer1) = c.ftIsCurrency0 ? (fIn, rIn) : (rIn, fIn);
         uint128 liq = LiquidityAmounts.getLiquidityForAmounts(sqrtPriceX96, sqrtLower, sqrtUpper, offer0, offer1);
-        if (liq == 0) return (0, 0);
+        if (liq != 0) return (0, 0); // MUTATION: the zero check is turned round
 
         (uint256 paid0, uint256 paid1) = _add(poolManager, key, liq);
         (fPaid, rPaid) = c.ftIsCurrency0 ? (paid0, paid1) : (paid1, paid0);
```

## MetaVifi #3153

the desk sells its fiat at the mint price and forgets the block's and the live street price.

- **Mutant:** [`3153.sol`](3153.sol)
- **Caught by:** [`rcMvTheDeskCanFillAWholePurchaseAfterASaleInItsBlock`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_otc_same_block_fill_point.spec#L57)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 3153`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_high_level/high_level_otc_same_block_fill_point.conf --rule rcMvTheDeskCanFillAWholePurchaseAfterASaleInItsBlock`

```diff
--- a/certora/munged/lib/OtcLib.sol
+++ b/certora/munged/lib/OtcLib.sol
@@ -518,7 +518,7 @@
         }
         // The vault sells the fiat at the lowest of the block price, the live price and the mint price.
         p = sBlock < ob.sLive ? sBlock : ob.sLive;
-        return p < mintPrice ? p : mintPrice;
+        return mintPrice; // MUTATION: the block and live prices are left out
     }
 
     /// @notice Returns the reverse high-water mark after decay, WAD
```

## MetaVifi #3154

a purchase pays out only the minted fiat tokens, and the ones the pool swapped back stay parked.

- **Mutant:** [`3154.sol`](3154.sol)
- **Caught by:** [`rcMvTheSamePurchaseWithTheDeskShutCanGiveMoreTokens`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_otc_same_block_desk_shut_point.spec#L30)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 3154`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_high_level/high_level_otc_same_block_desk_shut_point.conf --rule rcMvTheSamePurchaseWithTheDeskShutCanGiveMoreTokens`

```diff
--- a/src/lib/MintLib.sol
+++ b/src/lib/MintLib.sol
@@ -48,7 +48,7 @@
             uint256 swapF = VARQLib.swapRForF(poolManager, c, mintedR);
             c.zR -= mintedR; // the minted redemption tokens leave the parked book for the pool
             c.zF += swapF; // the fiat tokens the pool swapped back
-            ftOut = mintedF + swapF;
+            ftOut = mintedF; // MUTATION: the swapped fiat tokens stay parked
             c.zF -= ftOut; // paid out by the core after this returns
         }
         ftOut += otcFt;
```

## MetaVifi #3159

an exit is sized by the audited formula, which rounds its square and its root down.

- **Mutant:** [`3159.sol`](3159.sol)
- **Caught by:** [`hlMvAnExitsSizeIsAtMostTheExactSmallerRoot`](../../specs/MetaVifi/MetaVifi_math_exit/MetaVifi_math_slice_exit_root.spec#L9)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 3159`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_math_exit/math_slice_exit_root_exact_answers.conf --rule hlMvAnExitsSizeIsAtMostTheExactSmallerRoot`

```diff
--- a/src/math/ExitMath.sol
+++ b/src/math/ExitMath.sol
@@ -27,7 +27,7 @@
     function optimalR(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) internal pure returns (uint256) {
         if (pR == 0) revert Errors.ExitMath__ZeroRate();
         if (exitF == 0) return 0;
-        return _root(exitF, xR, yF, pR);
+        return Math.mulDiv(exitF + yF + Math.mulDiv(pR, xR, 1e18) - Math.sqrt((Math.mulDiv(exitF + yF + Math.mulDiv(pR, xR, 1e18), exitF + yF + Math.mulDiv(pR, xR, 1e18), 1e18) - 4 * Math.mulDiv(Math.mulDiv(pR, xR, 1e18), exitF, 1e18)) * 1e18), 1e18, 2 * pR); // MUTATION: the quadratic solved directly in place of _root, its WAD-floored discriminant times 1e18 under the square root
     }
 
     /// @notice The same root as optimalR, reporting a zero rate as ok == false instead of reverting
```

## MetaVifi #3164

the core's theta sync answers the hook on a terminated currency, so a swap there is no longer refused. The caught example names the swapper as address 0, which the pool manager never passes; the hook only prints it in its event.

- **Mutant:** [`3164.sol`](3164.sol)
- **Caught by:** [`rvMsAStableSwapRefusesATerminatedCurrency`](../../specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_swap_refusal.spec#L10)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 3164`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi_LinkedssAMMHook/properties_swap_refusal_closed_pool.conf --rule rvMsAStableSwapRefusesATerminatedCurrency`

```diff
--- a/src/lib/TerminationLib.sol
+++ b/src/lib/TerminationLib.sol
@@ -259,7 +259,7 @@
         k = clocks[id];
         if (c.terminated) {
             // The ssAMM hook syncs inside every swap on its pool. Refusing its call also refuses the swap.
-            if (msg.sender == address(c.ssammKey.hooks)) revert Errors.Core__CurrencyTerminated(id);
+            // MUTATION: the hook's sync no longer refuses a terminated currency, so its swap goes on
             return (k, false);
         }
 
```

## MetaVifi #3165

the reverse fill buys fiat at the mint price, which a lower print lowers, not at the street price. The prover's example uses quotients the code cannot give; the break is shown on exact integers by two independent calculations.

- **Mutant:** [`3165.sol`](3165.sol)
- **Caught by:** [`hlMvAnOtcRoundTripAcrossAPrintPaysOutNoMoreThanItTook`](../../specs/MetaVifi/MetaVifi_otc_round_trip/MetaVifi_otc_slice_round_trip_print.spec#L11) · [`hlMvAnOtcRoundTripAcrossAnyPrintPaysOutNoMoreThanItTook`](../../specs/MetaVifi/MetaVifi_otc_round_trip/MetaVifi_otc_slice_round_trip_any_print.spec#L11)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 3165`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_otc_round_trip/otc_slice_round_trip_free_quotients.conf --rule hlMvAnOtcRoundTripAcrossAPrintPaysOutNoMoreThanItTook hlMvAnOtcRoundTripAcrossAnyPrintPaysOutNoMoreThanItTook`

```diff
--- a/certora/munged/lib/OtcLib.sol
+++ b/certora/munged/lib/OtcLib.sol
@@ -514,7 +514,7 @@
                 Math.mulDiv(markEff(ob.w.mark, ob.w.markTime, c.gamma), 1e18 - c.gamma, 1e18, Math.Rounding.Ceil);
             if (sBlock < floor) return 0;
             // The vault buys the fiat at the higher of the block and live prices.
-            return sBlock > ob.sLive ? sBlock : ob.sLive;
+            return mintPrice; // MUTATION: the mint price, not the street price
         }
         // The vault sells the fiat at the lowest of the block price, the live price and the mint price.
         p = sBlock < ob.sLive ? sBlock : ob.sLive;
```

## MetaVifi #3166

a mint below par prices every dollar at the old rate, also the ones past the redemption supply.

- **Mutant:** [`3166.sol`](3166.sol)
- **Caught by:** [`hlMvOnTheMintLegsSliceAMintFromBelowTheOracleRateEndsPastItOnlyByRounding`](../../specs/MetaVifi/MetaVifi_math/MetaVifi_mint_legs_slice_rate_by_roundings.spec#L25)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 3166`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_math/mint_legs_slice_rate_by_roundings.conf --rule hlMvOnTheMintLegsSliceAMintFromBelowTheOracleRateEndsPastItOnlyByRounding`

```diff
--- a/src/lib/CoreLib.sol
+++ b/src/lib/CoreLib.sol
@@ -80,7 +80,7 @@
     /// @dev Returns the redemption tokens a mint issues at lam until the crossing or the headroom limit, WAD
     function fundedR(DataTypes.Currency storage c, uint256 deltaU, uint256 lam) internal view returns (uint256) {
         if (lam == 1e18) return deltaU;
-        return VARQMath.fundedR(deltaU, lam, fundingBudget(c, lam), c.rt.totalSupply());
+        return VARQMath.fundedR(deltaU, lam, fundingBudget(c, lam), type(uint256).max); // MUTATION: no crossing supply, lam prices the whole mint
     }
 
     /// @dev The headroom available to fund above-par issuance, dollars in WAD
```

## MetaVifi #3167

lambda reads the supply ratio upside down, so a mint below the oracle rate issues almost no redemption.

- **Mutant:** [`3167.sol`](3167.sol)
- **Caught by:** [`hlMvOnTheMintLegsSliceAMintFromBelowTheOracleRateEndsPastItOnlyByRounding`](../../specs/MetaVifi/MetaVifi_math/MetaVifi_mint_legs_slice_rate_by_roundings.spec#L25)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 3167`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_math/mint_legs_slice_rate_by_roundings.conf --rule hlMvOnTheMintLegsSliceAMintFromBelowTheOracleRateEndsPastItOnlyByRounding`

```diff
--- a/src/lib/CoreLib.sol
+++ b/src/lib/CoreLib.sol
@@ -69,7 +69,7 @@
     function lambda(DataTypes.Currency storage c, uint256 rate) internal view returns (uint256) {
         if (rate == 0) revert Errors.Core__ReferenceRateZero();
         uint256 sR = c.rt.totalSupply();
-        uint256 protocolRate = Math.mulDiv(c.ft.totalSupply(), 1e18, sR); // fiat supply over redemption supply
+        uint256 protocolRate = Math.mulDiv(sR, 1e18, c.ft.totalSupply()); // MUTATION: redemption over fiat supply
         uint256 fr = Math.mulDiv(protocolRate, 1e18, rate);
         // A rate above 1 is a subsidy, paid from headroom; with too little headroom none is quoted. It only
         // caps a rate above 1, so it never releases below par.
```

## MetaVifi #3175

the desk forgets its highest street price at once, so a price lifted a day ago no longer shuts its buying.

- **Mutant:** [`3175.sol`](3175.sol)
- **Caught by:** [`rcMvTheDeskBuysNothingOfASaleADayAfterOneCallersTrades`](../../specs/MetaVifi/MetaVifi_high_level/MetaVifi_high_level_otc_price_lift_exit_point.spec#L32)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 3175`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_high_level/high_level_otc_price_lift_exit_point.conf --rule rcMvTheDeskBuysNothingOfASaleADayAfterOneCallersTrades`

```diff
--- a/certora/munged/lib/OtcLib.sol
+++ b/certora/munged/lib/OtcLib.sol
@@ -531,7 +531,7 @@
             elapsed = uint32(block.timestamp) - markTime; // 32-bit wrap, correct for gaps under 136 years
         }
         uint256 cut = Math.mulDiv(mark, gamma * elapsed, 1e18 * MARK_DECAY_PERIOD);
-        return cut >= mark ? 0 : mark - cut;
+        return 0; // MUTATION: the highest price is forgotten at once
     }
 
     /// @notice Returns the observer word for ccy
```

## MetaVifi #3186

a write-down leaves the venue's watermark where it was before the call. The prover's example starts from a venue no listing can create; the break is shown on exact integers from a real start by two independent calculations.

- **Mutant:** [`3186.sol`](3186.sol)
- **Caught by:** [`hlMvAWriteDownSetsTheVenuesWatermarkToTheWrittenValue`](../../specs/MetaVifi/MetaVifi_venues/MetaVifi_venues_issue_restatements.spec#L36)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh MetaVifi 3186`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi/MetaVifi_venues/venues_write_down_value_raise_stand_in.conf --rule hlMvAWriteDownSetsTheVenuesWatermarkToTheWrittenValue`

```diff
--- a/src/lib/WaterfallLib.sol
+++ b/src/lib/WaterfallLib.sol
@@ -145,7 +145,7 @@
         (newAU, shortfall, booked) = _markLoss(currencies, currencyIds, aycMarked, ctx);
         // A write-down states what the venue is worth, so the watermark moves to w whatever absorbed the fall. A
         // shortfall escalates into the raise, which reads the venue at w.
-        aycMarked[venue] = w;
+        aycMarked[venue] = ctx.marked; // MUTATION: the watermark put back to what it was before the write-down
         emit IAYCRegistry.AdapterWrittenDown(venue, w, booked, evidence);
     }
 
```

