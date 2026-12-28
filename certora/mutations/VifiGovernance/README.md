# Mutations for `VifiGovernance` (`src/VifiGovernance.sol`)

Each numbered file breaks the contract above with one focused edit of a single line; the listed rule(s) caught it. <!-- Generated from the mutant files; do not edit by hand. -->

| # | What we test |
|---|---|
| [28](#vifigovernance-28) | the keeper's binder maps createCurrency to the Curator a second time in writeDown's slot.<br>Caught by: [`hlGvTheKeepersBinderMapsItsTable`](../../specs/VifiGovernance/VifiGovernance_properties.spec#L117) |

## VifiGovernance #28

the keeper's binder maps createCurrency to the Curator a second time in writeDown's slot.

- **Mutant:** [`28.sol`](28.sol)
- **Caught by:** [`hlGvTheKeepersBinderMapsItsTable`](../../specs/VifiGovernance/VifiGovernance_properties.spec#L117)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiGovernance 28`
- **Run on clean src:** `certoraRun certora/confs/VifiGovernance/properties.conf --rule hlGvTheKeepersBinderMapsItsTable`

```diff
--- a/src/VifiGovernance.sol
+++ b/src/VifiGovernance.sol
@@ -232,7 +232,7 @@
         // core because a write-down past the vault's claim raises, which needs a lock.
         bytes4[] memory curatorSelectors = new bytes4[](2);
         curatorSelectors[0] = VifiKeeper.createCurrency.selector;
-        curatorSelectors[1] = VifiKeeper.writeDown.selector;
+        curatorSelectors[1] = VifiKeeper.createCurrency.selector; // MUTATION: createCurrency bound twice
         _bind(keeper, curatorSelectors, CURATOR_ROLE);
 
         bytes4[] memory allocatorSelectors = new bytes4[](2);
```

