# Mutations for `OracleGate` (`src/oracle/OracleGate.sol`)

Each numbered file breaks the contract above with one focused edit of a single line; the listed rule(s) caught it. <!-- Generated from the mutant files; do not edit by hand. -->

| # | What we test |
|---|---|
| [27](#oraclegate-27) | poke measures a print's age against the staleness age instead of the maximum print age, so a print older than the print age is accepted, up to the staleness age.<br>Caught by: [`hlOgAcceptedPrintWasSignedWithinThePrintAge`](../../specs/oracle/OracleGate/OracleGate_properties.spec#L367) |
| [80](#oraclegate-80) | poke checks a print's age against the move window instead of the print age, so a print older than the currency's own print age is accepted as long as it is within the move window.<br>Caught by: [`acceptedPrintObservedWithinTheLongestAgeAndOneDelayOfAcceptance`](../../specs/oracle/OracleGate/OracleGate_valid_state_fixed_clocks.spec#L19) · [`pendingDeadlineWithinTheLongestAgeAndOneDelayOfItsSignature`](../../specs/oracle/OracleGate/OracleGate_valid_state_fixed_clocks.spec#L9) |
| [84](#oraclegate-84) | registration starts a currency's first window with one move already spent, so the window shows a move spent while the currency has accepted no print.<br>Caught by: [`hlOgRegisterCurrencyStartsWithNothingSpent`](../../specs/oracle/OracleGate/OracleGate_properties.spec#L545) |
| [105](#oraclegate-105) | the staleness test of a print measures the time since the last acceptance instead of the print's own age, so a print older than the longest print age is accepted while the last acceptance is recent.<br>Caught by: [`acceptedPrintObservedWithinTheLongestAgeAndOneDelayOfAcceptance`](../../specs/oracle/OracleGate/OracleGate_valid_state_fixed_clocks.spec#L19) · [`pendingDeadlineWithinTheLongestAgeAndOneDelayOfItsSignature`](../../specs/oracle/OracleGate/OracleGate_valid_state_fixed_clocks.spec#L9) |
| [109](#oraclegate-109) | a guard retune after the move window ended resets the moves spent to the old move budget instead of zero, so a currency with no accepted print shows moves spent.<br>Caught by: [`vtOgSpentMovesMoveOnlyThroughPokeARebindOrAReset`](../../specs/oracle/OracleGate/OracleGate_properties_fixed_spend.spec#L16) · [`stOgSpentMovesGrowOnlyWithAChargedPrint`](../../specs/oracle/OracleGate/OracleGate_properties_fixed_spend.spec#L52) · [`stOgAWindowAdvancedWithNoChargedPrintStartsUnspent`](../../specs/oracle/OracleGate/OracleGate_properties_fixed_spend.spec#L67) |
| [150](#oraclegate-150) | poke refuses a print whose age is exactly the currency's longest allowed age.<br>Caught by: [`rcOgAPriceAcceptedAtTheLongestAgeCanGoLiveAnHourLater`](../../specs/oracle/OracleGate/OracleGate_properties_live_price_points.spec#L15) |
| [151](#oraclegate-151) | poke accepts a print without charging its move to the window's budget.<br>Caught by: [`rcOgAPriceCanBeChargedWhileNoneHasGoneLive`](../../specs/oracle/OracleGate/OracleGate_properties_live_price_points.spec#L29) |

## OracleGate #27

poke measures a print's age against the staleness age instead of the maximum print age, so a print older than the print age is accepted, up to the staleness age.

- **Mutant:** [`27.sol`](27.sol)
- **Caught by:** [`hlOgAcceptedPrintWasSignedWithinThePrintAge`](../../specs/oracle/OracleGate/OracleGate_properties.spec#L367)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh OracleGate 27`
- **Run on clean src:** `certoraRun certora/confs/oracle/OracleGate/properties_print_age_from_registration.conf --rule hlOgAcceptedPrintWasSignedWithinThePrintAge`

```diff
--- a/src/oracle/OracleGate.sol
+++ b/src/oracle/OracleGate.sol
@@ -111,7 +111,7 @@
         if (publishedAt <= _lastAcceptedPublishedAt(currencyId, state)) {
             return _reject(currencyId, DataTypes.RejectReason.ALREADY_ACCEPTED, printRate);
         }
-        if (block.timestamp - publishedAt > state.guard.tauO) {
+        if (block.timestamp - publishedAt > state.guard.tauStale) { // MUTATION: the print age judged against the staleness age
             return _reject(currencyId, DataTypes.RejectReason.STALE_PUBLICATION, printRate);
         }
         // A print outside the admitted rates is refused whole: it is never pending and never live, so the
```

## OracleGate #80

poke checks a print's age against the move window instead of the print age, so a print older than the currency's own print age is accepted as long as it is within the move window.

- **Mutant:** [`80.sol`](80.sol)
- **Caught by:** [`acceptedPrintObservedWithinTheLongestAgeAndOneDelayOfAcceptance`](../../specs/oracle/OracleGate/OracleGate_valid_state_fixed_clocks.spec#L19) · [`pendingDeadlineWithinTheLongestAgeAndOneDelayOfItsSignature`](../../specs/oracle/OracleGate/OracleGate_valid_state_fixed_clocks.spec#L9)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh OracleGate 80`
- **Run on clean src:** `certoraRun certora/confs/oracle/OracleGate/valid_state_fixed_clocks.conf --rule acceptedPrintObservedWithinTheLongestAgeAndOneDelayOfAcceptance pendingDeadlineWithinTheLongestAgeAndOneDelayOfItsSignature`

```diff
--- a/src/oracle/OracleGate.sol
+++ b/src/oracle/OracleGate.sol
@@ -111,7 +111,7 @@
         if (publishedAt <= _lastAcceptedPublishedAt(currencyId, state)) {
             return _reject(currencyId, DataTypes.RejectReason.ALREADY_ACCEPTED, printRate);
         }
-        if (block.timestamp - publishedAt > state.guard.tauO) {
+        if (block.timestamp - publishedAt > state.guard.tauM) { // MUTATION: the move window in place of the print age
             return _reject(currencyId, DataTypes.RejectReason.STALE_PUBLICATION, printRate);
         }
         // A print outside the admitted rates is refused whole: it is never pending and never live, so the
```

## OracleGate #84

registration starts a currency's first window with one move already spent, so the window shows a move spent while the currency has accepted no print.

- **Mutant:** [`84.sol`](84.sol)
- **Caught by:** [`hlOgRegisterCurrencyStartsWithNothingSpent`](../../specs/oracle/OracleGate/OracleGate_properties.spec#L545)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh OracleGate 84`
- **Run on clean src:** `certoraRun certora/confs/oracle/OracleGate/properties.conf --rule hlOgRegisterCurrencyStartsWithNothingSpent`

```diff
--- a/src/oracle/OracleGate.sol
+++ b/src/oracle/OracleGate.sol
@@ -69,7 +69,7 @@
             acceptedPublishedAt: 0,
             // forge-lint: disable-next-line(unsafe-typecast) , block.timestamp cannot exceed type(uint64).max (year ~586 billion) for the lifetime of this chain; the + tauM addition is checked uint64 arithmetic
             windowEnd: uint64(block.timestamp) + limits.tauM,
-            moveAccumBps: 0,
+            moveAccumBps: 1, // MUTATION: the first window starts with one move spent
             pendingRate: 0,
             pendingDeadline: 0,
             pendingPublishedAt: 0,
```

## OracleGate #105

the staleness test of a print measures the time since the last acceptance instead of the print's own age, so a print older than the longest print age is accepted while the last acceptance is recent.

- **Mutant:** [`105.sol`](105.sol)
- **Caught by:** [`acceptedPrintObservedWithinTheLongestAgeAndOneDelayOfAcceptance`](../../specs/oracle/OracleGate/OracleGate_valid_state_fixed_clocks.spec#L19) · [`pendingDeadlineWithinTheLongestAgeAndOneDelayOfItsSignature`](../../specs/oracle/OracleGate/OracleGate_valid_state_fixed_clocks.spec#L9)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh OracleGate 105`
- **Run on clean src:** `certoraRun certora/confs/oracle/OracleGate/valid_state_fixed_clocks.conf --rule acceptedPrintObservedWithinTheLongestAgeAndOneDelayOfAcceptance pendingDeadlineWithinTheLongestAgeAndOneDelayOfItsSignature`

```diff
--- a/src/oracle/OracleGate.sol
+++ b/src/oracle/OracleGate.sol
@@ -111,7 +111,7 @@
         if (publishedAt <= _lastAcceptedPublishedAt(currencyId, state)) {
             return _reject(currencyId, DataTypes.RejectReason.ALREADY_ACCEPTED, printRate);
         }
-        if (block.timestamp - publishedAt > state.guard.tauO) {
+        if (block.timestamp - state.acceptedAt > state.guard.tauO) { // MUTATION: the print age measured from the last acceptance
             return _reject(currencyId, DataTypes.RejectReason.STALE_PUBLICATION, printRate);
         }
         // A print outside the admitted rates is refused whole: it is never pending and never live, so the
```

## OracleGate #109

a guard retune after the move window ended resets the moves spent to the old move budget instead of zero, so a currency with no accepted print shows moves spent.

- **Mutant:** [`109.sol`](109.sol)
- **Caught by:** [`vtOgSpentMovesMoveOnlyThroughPokeARebindOrAReset`](../../specs/oracle/OracleGate/OracleGate_properties_fixed_spend.spec#L16) · [`stOgSpentMovesGrowOnlyWithAChargedPrint`](../../specs/oracle/OracleGate/OracleGate_properties_fixed_spend.spec#L52) · [`stOgAWindowAdvancedWithNoChargedPrintStartsUnspent`](../../specs/oracle/OracleGate/OracleGate_properties_fixed_spend.spec#L67)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh OracleGate 109`
- **Run on clean src:** `certoraRun certora/confs/oracle/OracleGate/properties_fixed_spend.conf --rule vtOgSpentMovesMoveOnlyThroughPokeARebindOrAReset stOgSpentMovesGrowOnlyWithAChargedPrint stOgAWindowAdvancedWithNoChargedPrintStartsUnspent`

```diff
--- a/src/oracle/OracleGate.sol
+++ b/src/oracle/OracleGate.sol
@@ -321,7 +321,7 @@
         // End an expired window under the old duration before a retune can change future windows.
         if (block.timestamp >= state.windowEnd) {
             _rollWindow(state);
-            state.moveAccumBps = 0;
+            state.moveAccumBps = state.guard.moveBudgetBps; // MUTATION: the spent moves reset to the old budget
         }
         state.guard = limits;
         emit IOracleGate.GuardTuned(
```

## OracleGate #150

poke refuses a print whose age is exactly the currency's longest allowed age.

- **Mutant:** [`150.sol`](150.sol)
- **Caught by:** [`rcOgAPriceAcceptedAtTheLongestAgeCanGoLiveAnHourLater`](../../specs/oracle/OracleGate/OracleGate_properties_live_price_points.spec#L15)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh OracleGate 150`
- **Run on clean src:** `certoraRun certora/confs/oracle/OracleGate/properties_live_price_points.conf --rule rcOgAPriceAcceptedAtTheLongestAgeCanGoLiveAnHourLater`

```diff
--- a/src/oracle/OracleGate.sol
+++ b/src/oracle/OracleGate.sol
@@ -111,7 +111,7 @@
         if (publishedAt <= _lastAcceptedPublishedAt(currencyId, state)) {
             return _reject(currencyId, DataTypes.RejectReason.ALREADY_ACCEPTED, printRate);
         }
-        if (block.timestamp - publishedAt > state.guard.tauO) {
+        if (block.timestamp - publishedAt >= state.guard.tauO) { // MUTATION: a print exactly at the longest age refused
             return _reject(currencyId, DataTypes.RejectReason.STALE_PUBLICATION, printRate);
         }
         // A print outside the admitted rates is refused whole: it is never pending and never live, so the
```

## OracleGate #151

poke accepts a print without charging its move to the window's budget.

- **Mutant:** [`151.sol`](151.sol)
- **Caught by:** [`rcOgAPriceCanBeChargedWhileNoneHasGoneLive`](../../specs/oracle/OracleGate/OracleGate_properties_live_price_points.spec#L29)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh OracleGate 151`
- **Run on clean src:** `certoraRun certora/confs/oracle/OracleGate/properties_live_price_points.conf --rule rcOgAPriceCanBeChargedWhileNoneHasGoneLive`

```diff
--- a/src/oracle/OracleGate.sol
+++ b/src/oracle/OracleGate.sol
@@ -141,7 +141,7 @@
 
         _rollWindow(state);
         // forge-lint: disable-next-line(unsafe-typecast) , a nonzero move passed the budget check and a zero move preserves a previously capped sum
-        state.moveAccumBps = uint64(nextAccum);
+        state.moveAccumBps = uint64(nextAccum - moveBps); // MUTATION: an accepted print's move is not charged
         if (moveBps == 0) {
             // An unchanged rate moves no price, so it refreshes the live rate at once and supersedes any
             // pending print, whose charge was taken back above.
```

