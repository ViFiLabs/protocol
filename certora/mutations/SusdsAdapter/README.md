# Mutations for `SusdsAdapter` (`src/ayc/SusdsAdapter.sol`)

Each numbered file breaks the contract above with one fault, a single focused edit unless the mutant is marked with more; the listed rule(s) caught it. <!-- Generated from the mutant files; do not edit by hand. -->

Entries under this group also break files it consumes: `src/ayc/BaseAYCAdapter.sol`.

| # | What we test |
|---|---|
| [25](#susdsadapter-25) | a deposit of no USDC skips the PSM3 swap, so it goes through instead of being refused.<br>Caught by: [`rvAyDepositThroughPsm3RefusesNothing`](../../specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L111) |
| [26](#susdsadapter-26) | the deposit names a floor one sUSDS unit under the premium bound's, so a quote one unit short goes through.<br>Caught by: [`rvAyDepositThroughPsm3RefusesAQuoteUnderTheFloor`](../../specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L129) |
| [27](#susdsadapter-27) | a deposit of no USDC skips the PSM3 swap, so it goes through instead of being refused.<br>Caught by: [`rvAyDepositThroughPsm3AtOneRateRefusesNothing`](../../specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate_reverts.spec#L44) |
| [29](#susdsadapter-29) | a pull asks the venue for half the amount and no longer checks the payment, so the position keeps value the core was owed.<br>Caught by: [`hlAySusdsAPullOfTheValuationLeavesAtMostTheValueAboveIt`](../../specs/ayc/SusdsAdapter/SusdsAdapter_issue_restatements.spec#L14)<br>Two-edit mutant: one fault, written in two places of the code |
| [40](#susdsadapter-40) | the deposit asks PSM3 for no minimum of sUSDS, so any price of sUSDS goes through.<br>Caught by: [`rvAyDepositThroughPsm3AtOneRateRefusesAQuoteUnderTheFloor`](../../specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate_reverts.spec#L62) |

## SusdsAdapter #25

a deposit of no USDC skips the PSM3 swap, so it goes through instead of being refused.

- **Mutant:** [`25.sol`](25.sol)
- **Caught by:** [`rvAyDepositThroughPsm3RefusesNothing`](../../specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L111)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh SusdsAdapter 25`
- **Run on clean src:** `certoraRun certora/confs/ayc/SusdsAdapter/properties.conf --rule rvAyDepositThroughPsm3RefusesNothing`

```diff
--- a/src/ayc/SusdsAdapter.sol
+++ b/src/ayc/SusdsAdapter.sol
@@ -102,7 +102,7 @@
     function _deploy(uint256 usdcAmount) internal override {
         uint256 atPar = usdcAmount * USDC_TO_SUSDS;
         uint256 minOut = (atPar * BPS) / (BPS + i_maxPremiumBps);
-        i_psm.swapExactIn(address(i_usdc), address(i_susds), usdcAmount, minOut, address(this), 0);
+        if (usdcAmount != 0) i_psm.swapExactIn(address(i_usdc), address(i_susds), usdcAmount, minOut, address(this), 0); // MUTATION: a deposit of nothing skips the swap
     }
 
     /// @dev swapExactOut, so the core receives exactly what it asked for and PSM3's rounding lands on the
```

## SusdsAdapter #26

the deposit names a floor one sUSDS unit under the premium bound's, so a quote one unit short goes through.

- **Mutant:** [`26.sol`](26.sol)
- **Caught by:** [`rvAyDepositThroughPsm3RefusesAQuoteUnderTheFloor`](../../specs/ayc/SusdsAdapter/SusdsAdapter_properties.spec#L129)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh SusdsAdapter 26`
- **Run on clean src:** `certoraRun certora/confs/ayc/SusdsAdapter/properties.conf --rule rvAyDepositThroughPsm3RefusesAQuoteUnderTheFloor`

```diff
--- a/src/ayc/SusdsAdapter.sol
+++ b/src/ayc/SusdsAdapter.sol
@@ -101,7 +101,7 @@
     /// swap and so cannot bind. It refuses a rate provider that prices sUSDS far above its value
     function _deploy(uint256 usdcAmount) internal override {
         uint256 atPar = usdcAmount * USDC_TO_SUSDS;
-        uint256 minOut = (atPar * BPS) / (BPS + i_maxPremiumBps);
+        uint256 minOut = (atPar * BPS) / (BPS + i_maxPremiumBps) - 1; // MUTATION: the deposit floor one unit low
         i_psm.swapExactIn(address(i_usdc), address(i_susds), usdcAmount, minOut, address(this), 0);
     }
 
```

## SusdsAdapter #27

a deposit of no USDC skips the PSM3 swap, so it goes through instead of being refused.

- **Mutant:** [`27.sol`](27.sol)
- **Caught by:** [`rvAyDepositThroughPsm3AtOneRateRefusesNothing`](../../specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate_reverts.spec#L44)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh SusdsAdapter 27`
- **Run on clean src:** `certoraRun certora/confs/ayc/SusdsAdapter/properties_rate_reverts.conf --rule rvAyDepositThroughPsm3AtOneRateRefusesNothing`

```diff
--- a/src/ayc/SusdsAdapter.sol
+++ b/src/ayc/SusdsAdapter.sol
@@ -102,7 +102,7 @@
     function _deploy(uint256 usdcAmount) internal override {
         uint256 atPar = usdcAmount * USDC_TO_SUSDS;
         uint256 minOut = (atPar * BPS) / (BPS + i_maxPremiumBps);
-        i_psm.swapExactIn(address(i_usdc), address(i_susds), usdcAmount, minOut, address(this), 0);
+        if (usdcAmount != 0) i_psm.swapExactIn(address(i_usdc), address(i_susds), usdcAmount, minOut, address(this), 0); // MUTATION: a deposit of nothing skips the swap
     }
 
     /// @dev swapExactOut, so the core receives exactly what it asked for and PSM3's rounding lands on the
```

## SusdsAdapter #29

a pull asks the venue for half the amount and no longer checks the payment, so the position keeps value the core was owed.

- **Mutant:** [`29.sol`](29.sol)
- Two-edit mutant: one fault, written in two places of the code
- **Caught by:** [`hlAySusdsAPullOfTheValuationLeavesAtMostTheValueAboveIt`](../../specs/ayc/SusdsAdapter/SusdsAdapter_issue_restatements.spec#L14)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh SusdsAdapter 29`
- **Run on clean src:** `certoraRun certora/confs/ayc/SusdsAdapter/issue_restatements.conf --rule hlAySusdsAPullOfTheValuationLeavesAtMostTheValueAboveIt`

```diff
--- a/src/ayc/BaseAYCAdapter.sol
+++ b/src/ayc/BaseAYCAdapter.sol
@@ -62,11 +62,10 @@
         if (usdcOut != 0) {
             principal = usdcOut >= value ? 0 : Math.mulDiv(principal, value - usdcOut, value);
         }
-        _withdraw(usdcOut, to);
+        _withdraw(usdcOut / 2, to); // MUTATION: a pull asks the venue for half, its payment check deleted
         // Checked after the interaction. A revert undoes this venue's whole pull, basis cut included,
         // and the core then empties the venue in one full pull or moves to its next venue.
         uint256 received = i_usdc.balanceOf(to) - beforeBalance;
-        require(received == usdcOut, Errors.AYCAdapter__PaymentMismatch(usdcOut, received));
         if (usdcOut != 0) {
             uint256 afterValue = valuationInUSDC();
             consumed = value > afterValue ? value - afterValue : 0;
```

## SusdsAdapter #40

the deposit asks PSM3 for no minimum of sUSDS, so any price of sUSDS goes through.

- **Mutant:** [`40.sol`](40.sol)
- **Caught by:** [`rvAyDepositThroughPsm3AtOneRateRefusesAQuoteUnderTheFloor`](../../specs/ayc/SusdsAdapter/SusdsAdapter_properties_rate_reverts.spec#L62)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh SusdsAdapter 40`
- **Run on clean src:** `certoraRun certora/confs/ayc/SusdsAdapter/properties_rate_reverts.conf --rule rvAyDepositThroughPsm3AtOneRateRefusesAQuoteUnderTheFloor`

```diff
--- a/src/ayc/SusdsAdapter.sol
+++ b/src/ayc/SusdsAdapter.sol
@@ -101,7 +101,7 @@
     /// swap and so cannot bind. It refuses a rate provider that prices sUSDS far above its value
     function _deploy(uint256 usdcAmount) internal override {
         uint256 atPar = usdcAmount * USDC_TO_SUSDS;
-        uint256 minOut = (atPar * BPS) / (BPS + i_maxPremiumBps);
+        uint256 minOut = 0; // MUTATION: the deposit names no floor
         i_psm.swapExactIn(address(i_usdc), address(i_susds), usdcAmount, minOut, address(this), 0);
     }
 
```

