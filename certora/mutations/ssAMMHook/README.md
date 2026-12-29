# Mutations for `ssAMMHook` (`src/hooks/ssAMMHook.sol`)

Each numbered file breaks the contract above with one focused edit of a single line; the listed rule(s) caught it. <!-- Generated from the mutant files; do not edit by hand. -->

| # | What we test |
|---|---|
| [192](#ssammhook-192) | an exit records a refused leg only when both legs are refused, so a single one is neither paid nor kept.<br>Caught by: [`hlMsACompletedPayoutsSlicesPaidOrHeldMeetBothMinima`](../../specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_refused_leg.spec#L23) · [`rcMsAPayoutCanCompleteWithItsFiatLegHeldUnderAPositiveMinimum`](../../specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_refused_leg.spec#L48) |
| [195](#ssammhook-195) | an exit reverts when either token refuses its leg, instead of keeping that leg for the owner.<br>Caught by: [`hlSsARipePayoutPaysTheFtLegWhenTheRwaFiatRefuses`](../../specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level_refusing_fiat.spec#L27) · [`hlSsABookClaimPaysTheFtLegWhenTheRwaFiatRefuses`](../../specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level_refusing_fiat.spec#L51) |
| [199](#ssammhook-199) | the stable pool no longer checks that the factory opens it.<br>Caught by: [`rvSsThePoolAdmitsOneOpenerOnly`](../../specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound_opener.spec#L20) |
| [203](#ssammhook-203) | an escrow claim pays the first leg out but leaves it in the pool's escrow total.<br>Caught by: [`currencyZeroEscrowSumsToTheTotal`](../../specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L173) |
| [204](#ssammhook-204) | an escrow claim pays the second leg out but leaves it in the pool's escrow total.<br>Caught by: [`currencyOneEscrowSumsToTheTotal`](../../specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L178) |
| [208](#ssammhook-208) | a withdrawal request for every share the owner holds is refused, so no Guarantor can leave in full.<br>Caught by: [`rcSsAGuarantorCanAskToWithdrawNearlyTheWholePool`](../../specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_variable_transitions_pending_width_point.spec#L30) |

## ssAMMHook #192

an exit records a refused leg only when both legs are refused, so a single one is neither paid nor kept.

- **Mutant:** [`192.sol`](192.sol)
- **Caught by:** [`hlMsACompletedPayoutsSlicesPaidOrHeldMeetBothMinima`](../../specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_refused_leg.spec#L23) · [`rcMsAPayoutCanCompleteWithItsFiatLegHeldUnderAPositiveMinimum`](../../specs/MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_properties_refused_leg.spec#L48)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh ssAMMHook 192`
- **Run on clean src:** `certoraRun certora/confs/MetaVifi_LinkedssAMMHook/properties_refused_leg.conf --rule hlMsACompletedPayoutsSlicesPaidOrHeldMeetBothMinima rcMsAPayoutCanCompleteWithItsFiatLegHeldUnderAPositiveMinimum`

```diff
--- a/src/hooks/ssAMMHook.sol
+++ b/src/hooks/ssAMMHook.sol
@@ -584,7 +584,7 @@
 
         uint256 held0 = amount0 - paid0;
         uint256 held1 = amount1 - paid1;
-        if (held0 != 0 || held1 != 0) {
+        if (held0 != 0 && held1 != 0) { // MUTATION: one refused leg is not recorded
             escrow0Of[to] += held0;
             escrow1Of[to] += held1;
             escrowTotal0 = (escrowTotal0 + held0).toUint128();
```

## ssAMMHook #195

an exit reverts when either token refuses its leg, instead of keeping that leg for the owner.

- **Mutant:** [`195.sol`](195.sol)
- **Caught by:** [`hlSsARipePayoutPaysTheFtLegWhenTheRwaFiatRefuses`](../../specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level_refusing_fiat.spec#L27) · [`hlSsABookClaimPaysTheFtLegWhenTheRwaFiatRefuses`](../../specs/hooks/ssAMMHook/ssAMMHook_calls/ssAMMHook_high_level_refusing_fiat.spec#L51)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh ssAMMHook 195`
- **Run on clean src:** `certoraRun certora/confs/hooks/ssAMMHook/ssAMMHook_calls/high_level_refusing_fiat.conf --rule hlSsARipePayoutPaysTheFtLegWhenTheRwaFiatRefuses hlSsABookClaimPaysTheFtLegWhenTheRwaFiatRefuses`

```diff
--- a/src/hooks/ssAMMHook.sol
+++ b/src/hooks/ssAMMHook.sol
@@ -584,7 +584,7 @@
 
         uint256 held0 = amount0 - paid0;
         uint256 held1 = amount1 - paid1;
-        if (held0 != 0 || held1 != 0) {
+        if (held0 != 0 || held1 != 0) { revert Errors.ssAMM__EscrowRefused(); // MUTATION: a refused leg stops the exit
             escrow0Of[to] += held0;
             escrow1Of[to] += held1;
             escrowTotal0 = (escrowTotal0 + held0).toUint128();
```

## ssAMMHook #199

the stable pool no longer checks that the factory opens it.

- **Mutant:** [`199.sol`](199.sol)
- **Caught by:** [`rvSsThePoolAdmitsOneOpenerOnly`](../../specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_unbound_opener.spec#L20)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh ssAMMHook 199`
- **Run on clean src:** `certoraRun certora/confs/hooks/ssAMMHook/ssAMMHook_invariants/unbound_opener_admitted.conf --rule rvSsThePoolAdmitsOneOpenerOnly`

```diff
--- a/src/hooks/ssAMMHook.sol
+++ b/src/hooks/ssAMMHook.sol
@@ -172,7 +172,7 @@
         override
         returns (bytes4)
     {
-        if (sender != IBindings(i_metaVifi).factory()) revert Errors.ssAMM__NotFactory();
+        // MUTATION: any sender opens the pool
         uint256 scale0 = wadScale(key.currency0);
         uint256 scale1 = wadScale(key.currency1);
         bytes4 selector = super._beforeInitialize(sender, key, sqrtPriceX96);
```

## ssAMMHook #203

an escrow claim pays the first leg out but leaves it in the pool's escrow total.

- **Mutant:** [`203.sol`](203.sol)
- **Caught by:** [`currencyZeroEscrowSumsToTheTotal`](../../specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L173)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh ssAMMHook 203`
- **Run on clean src:** `certoraRun certora/confs/hooks/ssAMMHook/ssAMMHook_invariants/valid_state_refusing_leg.conf --rule currencyZeroEscrowSumsToTheTotal`

```diff
--- a/src/hooks/ssAMMHook.sol
+++ b/src/hooks/ssAMMHook.sol
@@ -475,7 +475,7 @@
 
         delete escrow0Of[owner];
         delete escrow1Of[owner];
-        escrowTotal0 -= held0.toUint128();
+         // MUTATION: the total keeps the first leg just claimed
         escrowTotal1 -= held1.toUint128();
 
         PoolKey memory key = poolKey();
```

## ssAMMHook #204

an escrow claim pays the second leg out but leaves it in the pool's escrow total.

- **Mutant:** [`204.sol`](204.sol)
- **Caught by:** [`currencyOneEscrowSumsToTheTotal`](../../specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_valid_state.spec#L178)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh ssAMMHook 204`
- **Run on clean src:** `certoraRun certora/confs/hooks/ssAMMHook/ssAMMHook_invariants/valid_state_refusing_leg.conf --rule currencyOneEscrowSumsToTheTotal`

```diff
--- a/src/hooks/ssAMMHook.sol
+++ b/src/hooks/ssAMMHook.sol
@@ -476,7 +476,7 @@
         delete escrow0Of[owner];
         delete escrow1Of[owner];
         escrowTotal0 -= held0.toUint128();
-        escrowTotal1 -= held1.toUint128();
+         // MUTATION: the total keeps the second leg just claimed
 
         PoolKey memory key = poolKey();
         if (held0 != 0 && _tryPay(key.currency0, held0, owner, gasleft())) amount0 = held0;
```

## ssAMMHook #208

a withdrawal request for every share the owner holds is refused, so no Guarantor can leave in full.

- **Mutant:** [`208.sol`](208.sol)
- **Caught by:** [`rcSsAGuarantorCanAskToWithdrawNearlyTheWholePool`](../../specs/hooks/ssAMMHook/ssAMMHook_invariants/ssAMMHook_variable_transitions_pending_width_point.spec#L30)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh ssAMMHook 208`
- **Run on clean src:** `certoraRun certora/confs/hooks/ssAMMHook/ssAMMHook_invariants/variable_transitions_pending_width_point.conf --rule rcSsAGuarantorCanAskToWithdrawNearlyTheWholePool`

```diff
--- a/src/hooks/ssAMMHook.sol
+++ b/src/hooks/ssAMMHook.sol
@@ -352,7 +352,7 @@
     /// @return unlocksAt When the owner's pending shares become withdrawable
     function requestRemoveLiquidity(address owner, uint256 sharesOut) external returns (uint256 unlocksAt) {
         _onlyMetaVifi();
-        if (sharesOut == 0 || sharesOut > shares[owner]) revert Errors.ssAMM__InsufficientShares();
+        if (sharesOut == 0 || sharesOut >= shares[owner]) revert Errors.ssAMM__InsufficientShares(); // MUTATION: a request for every share is refused
 
         uint256 index = _checkpointRent(owner);
         shares[owner] -= sharesOut;
```

