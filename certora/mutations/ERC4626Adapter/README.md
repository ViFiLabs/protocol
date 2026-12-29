# Mutations for `ERC4626Adapter` (`src/ayc/BaseAYCAdapter.sol`)

Each numbered file breaks the contract above with one fault, a single focused edit unless the mutant is marked with more; the listed rule(s) caught it. <!-- Generated from the mutant files; do not edit by hand. -->

| # | What we test |
|---|---|
| [14](#erc4626adapter-14) | the core only gate is inverted: it refuses the core and admits every other caller, so anyone can withdraw the venue's position to any receiver while the core can neither deposit nor withdraw.<br>Caught by: [`acAyNoCallerButTheCoreGetsThroughADoor`](../../specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L60) |
| [2695](#erc4626adapter-2695) | a pull asks the venue for half the amount and no longer checks the payment, so the position keeps value the core was owed.<br>Caught by: [`hlAyAPullOfTheValuationLeavesSharesWorthAtMostTheValueAboveIt`](../../specs/ayc/ERC4626Adapter/ERC4626Adapter_issue_restatements.spec#L15)<br>Two-edit mutant: one fault, written in two places of the code |

## ERC4626Adapter #14

the core only gate is inverted: it refuses the core and admits every other caller, so anyone can withdraw the venue's position to any receiver while the core can neither deposit nor withdraw.

- **Mutant:** [`14.sol`](14.sol)
- **Caught by:** [`acAyNoCallerButTheCoreGetsThroughADoor`](../../specs/ayc/ERC4626Adapter/ERC4626Adapter_properties.spec#L60)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh ERC4626Adapter 14`
- **Run on clean src:** `certoraRun certora/confs/ayc/ERC4626Adapter/properties.conf --rule acAyNoCallerButTheCoreGetsThroughADoor`

```diff
--- a/src/ayc/BaseAYCAdapter.sol
+++ b/src/ayc/BaseAYCAdapter.sol
@@ -90,7 +90,7 @@
     /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
 
     function _onlyMetaVifi() internal view {
-        require(msg.sender == i_metaVifi, Errors.AYCAdapter__NotMetaVifi());
+        require(msg.sender != i_metaVifi, Errors.AYCAdapter__NotMetaVifi()); // MUTATION: the gate test inverted
     }
 
     /// @dev Moves usdcAmount, already held here, into the venue
```

## ERC4626Adapter #2695

a pull asks the venue for half the amount and no longer checks the payment, so the position keeps value the core was owed.

- **Mutant:** [`2695.sol`](2695.sol)
- Two-edit mutant: one fault, written in two places of the code
- **Caught by:** [`hlAyAPullOfTheValuationLeavesSharesWorthAtMostTheValueAboveIt`](../../specs/ayc/ERC4626Adapter/ERC4626Adapter_issue_restatements.spec#L15)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh ERC4626Adapter 2695`
- **Run on clean src:** `certoraRun certora/confs/ayc/ERC4626Adapter/issue_restatements.conf --rule hlAyAPullOfTheValuationLeavesSharesWorthAtMostTheValueAboveIt`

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

