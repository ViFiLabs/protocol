# Respond to a pending loss

**For:** proposers, the engineers who watch the protocol and build the Safes' transactions.
**You need:** an RPC URL for the network, `cast`, and the [deployment record](../../../deployments/) for the `MetaVifi` and `VifiKeeper` addresses.
**Checked against:** the branch that adds the pending-loss window (protocol issue #416), before its release tag.

A venue loss that the pools cannot raise and that the live currencies' equity covers stays pending. The vault refuses `deposit`, `mint`, `fulfillEpoch` and `setFees` with `Vault__LossNotMarked`, and no redemption epoch is priced. When the loss has stood for longer than `pendingLossWindow()` (7 days), the next `markYield` or `realizeForLoss` closes live currencies in registry order until the loss is booked. A close is final. Until then, sending the missing dollars to the core ends the loss and nothing closes.

A caller can also make such a loss: expand a currency, call the permissionless `markYield`, then contract. The raise spends the parked fiat that the pool's capacity is sized from, so the remainder outlives the unwind. On the 100,000 USDC test fixture that round trip cost the caller 2,760.67 USDC and left a remainder of 770.05 USDC [T, audit of #416].

## Quick reference

| | |
|---|---|
| Symptom | `pendingLossSince()` is not zero, or the vault refuses with `Vault__LossNotMarked`. |
| Deadline | `pendingLossSince() + pendingLossWindow()`. The first mark after that time closes the first live currency in the registry. |
| Ends it | USDC sent to the core for the remainder, a venue recovery, fee income that places it, or a governance close that covers it. The next `markYield` ends the record. |
| A pause | Does not stop the window and does not toll it. A mark past the deadline closes a currency inside a pause. |

## Step 1: Watch

After every `markYield`, read the record:

1. `cast call <MetaVifi> "pendingLossSince()(uint256)"`. Zero means no loss is pending.
2. `cast call <MetaVifi> "pendingLossWindow()(uint256)"`.
3. Alert when the first value is not zero, with the deadline: the first value plus the second.
4. Read the remainder: `cast call <MetaVifi> "vaultLiquidity()(uint256,uint256,bool)"` returns `lossMarked` last. It is `false` while a loss above one raw USDC unit stands.

The raise also emits `Realized(residual, realized, unmet)`. A nonzero `unmet` after a mark is the remainder.

## Step 2: Find the remainder

1. The books less the backing is the remainder: `MetaVifi.aU()` plus `tU()` plus each currency's escrow, less the core's USDC balance and `aycStatus()`'s first value. The test suite's `BackingBound` library has the same sum.
2. Check whether a recovery is coming: `MetaVifi.aycStatus()` lists unreadable venues, and `silentSince(venue)` shows a silent one. A venue that reads silent at a mark keeps the record open, so a silent venue does not stop the clock.

## Step 3: Respond before the deadline

1. If the venue is expected to recover inside the window, do nothing. The next mark after the recovery ends the record.
2. Otherwise send the remainder, in USDC, to the core address from any account. It counts as backing at once and books nothing. Then call `VifiKeeper.markYield()`, which anyone can do, and read `pendingLossSince()` again. It must be zero.
3. If the remainder is large, tell the Curator and Guardian before the deadline. They can close a currency on their own terms with the co-sign and `declareTermination`, which spends that currency's vault take on the loss and avoids a forced close of the first currency in the registry.

**Confirm:** `pendingLossSince()` returns zero and `vaultLiquidity()` returns `lossMarked` true.
