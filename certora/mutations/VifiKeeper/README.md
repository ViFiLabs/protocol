# Mutations for `VifiKeeper` (`src/VifiKeeper.sol`)

Each numbered file breaks the contract above with one focused edit of a single line; the listed rule(s) caught it. <!-- Generated from the mutant files; do not edit by hand. -->

| # | What we test |
|---|---|
| [119](#vifikeeper-119) | the keeper's price band on a depth addition passes when either bound holds, not both.<br>Caught by: [`rvVkAddDepthRefusesAPoolPriceOutsideItsBand`](../../specs/VifiKeeper/VifiKeeper_issue_restatements.spec#L42) |
| [120](#vifikeeper-120) | the keeper asks Permit2 for a signature over a zero witness, so the Issuer's signature names no params.<br>Caught by: [`hlVkCreateCurrencyRegistersOnlyTheHooksTheIssuerSigned`](../../specs/VifiKeeper/VifiKeeper_issue_restatements_genesis.spec#L50) |
| [137](#vifikeeper-137) | the keeper's stable pool calls ignore a pause of the whole protocol.<br>Caught by: [`rvVkEveryStablePoolEntryRefusesWhilePaused`](../../specs/VifiKeeper/VifiKeeper_reverts_paused.spec#L24) |
| [138](#vifikeeper-138) | the keeper's stable pool calls ignore a pause of their currency.<br>Caught by: [`rvVkEveryStablePoolEntryRefusesWhilePaused`](../../specs/VifiKeeper/VifiKeeper_reverts_paused.spec#L24) |

## VifiKeeper #119

the keeper's price band on a depth addition passes when either bound holds, not both.

- **Mutant:** [`119.sol`](119.sol)
- **Caught by:** [`rvVkAddDepthRefusesAPoolPriceOutsideItsBand`](../../specs/VifiKeeper/VifiKeeper_issue_restatements.spec#L42)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiKeeper 119`
- **Run on clean src:** `certoraRun certora/confs/VifiKeeper/issue_restatements.conf --rule rvVkAddDepthRefusesAPoolPriceOutsideItsBand`

```diff
--- a/src/VifiKeeper.sol
+++ b/src/VifiKeeper.sol
@@ -161,7 +161,7 @@
         DataTypes.Currency memory c = metaVifi.currency(id);
         (uint160 sqrtPriceX96,,,) = StateLibrary.getSlot0(poolManager, PoolIdLibrary.toId(c.vpammKey));
         require(
-            sqrtPriceX96 >= minSqrtPriceX96 && sqrtPriceX96 <= maxSqrtPriceX96,
+            sqrtPriceX96 >= minSqrtPriceX96 || sqrtPriceX96 <= maxSqrtPriceX96, // MUTATION: either bound, not both
             Errors.Keeper__PoolPriceOutOfBand(sqrtPriceX96, minSqrtPriceX96, maxSqrtPriceX96)
         );
         (rPooled, fPooled) = abi.decode(_run(Op.AddDepth, abi.encode(id, usdcFromHub)), (uint256, uint256));
```

## VifiKeeper #120

the keeper asks Permit2 for a signature over a zero witness, so the Issuer's signature names no params.

- **Mutant:** [`120.sol`](120.sol)
- **Caught by:** [`hlVkCreateCurrencyRegistersOnlyTheHooksTheIssuerSigned`](../../specs/VifiKeeper/VifiKeeper_issue_restatements_genesis.spec#L50)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiKeeper 120`
- **Run on clean src:** `certoraRun certora/confs/VifiKeeper/issue_restatements_genesis.conf --rule hlVkCreateCurrencyRegistersOnlyTheHooksTheIssuerSigned`

```diff
--- a/src/VifiKeeper.sol
+++ b/src/VifiKeeper.sol
@@ -365,7 +365,7 @@
             }),
             details,
             p.issuer,
-            _seedConsentHash(p, id),
+            bytes32(0), // MUTATION: a zero witness
             SEED_WITNESS_TYPESTRING,
             permit.signature
         );
```

## VifiKeeper #137

the keeper's stable pool calls ignore a pause of the whole protocol.

- **Mutant:** [`137.sol`](137.sol)
- **Caught by:** [`rvVkEveryStablePoolEntryRefusesWhilePaused`](../../specs/VifiKeeper/VifiKeeper_reverts_paused.spec#L24)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiKeeper 137`
- **Run on clean src:** `certoraRun certora/confs/VifiKeeper/reverts_paused.conf --rule rvVkEveryStablePoolEntryRefusesWhilePaused`

```diff
--- a/src/VifiKeeper.sol
+++ b/src/VifiKeeper.sol
@@ -408,7 +408,7 @@
     /// refused swap, so a caller sees one set of pause errors.
     function _whenNotPaused(bytes32 id) internal view {
         uint256 until = metaVifi.pausedUntil();
-        if (block.timestamp < until) revert Errors.ssAMM__ProtocolPaused(until);
+        // MUTATION: the protocol pause is not checked
         until = metaVifi.pausedUntilOf(id);
         if (block.timestamp < until) revert Errors.ssAMM__CurrencyPaused(id, until);
     }
```

## VifiKeeper #138

the keeper's stable pool calls ignore a pause of their currency.

- **Mutant:** [`138.sol`](138.sol)
- **Caught by:** [`rvVkEveryStablePoolEntryRefusesWhilePaused`](../../specs/VifiKeeper/VifiKeeper_reverts_paused.spec#L24)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiKeeper 138`
- **Run on clean src:** `certoraRun certora/confs/VifiKeeper/reverts_paused.conf --rule rvVkEveryStablePoolEntryRefusesWhilePaused`

```diff
--- a/src/VifiKeeper.sol
+++ b/src/VifiKeeper.sol
@@ -410,7 +410,7 @@
         uint256 until = metaVifi.pausedUntil();
         if (block.timestamp < until) revert Errors.ssAMM__ProtocolPaused(until);
         until = metaVifi.pausedUntilOf(id);
-        if (block.timestamp < until) revert Errors.ssAMM__CurrencyPaused(id, until);
+        // MUTATION: the currency pause is not checked
     }
 
     /// @dev The same gate as the core's: one canCall with immediate required, which a scheduled call
```

