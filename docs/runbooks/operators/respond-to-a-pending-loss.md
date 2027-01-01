# Respond to a pending loss

**For:** proposers, the engineers who watch the protocol and build the Safes' transactions.
**You need:** an RPC URL for the network, `cast`, and the [deployment record](../../../deployments/) for the `MetaVifi` and `VifiKeeper` addresses. `MetaVifi` is the proxy, never the logic contract.
**Checked against:** the branch that adds the pending-loss window (protocol issue #416), before its release tag.

A venue loss that the pools cannot raise and that the live currencies' equity covers stays pending. The vault refuses `deposit`, `mint`, `fulfillEpoch` and `setFees` with `Vault__LossNotMarked`, and no redemption epoch is priced. When the loss has stood for longer than `pendingLossWindow` (7 days), the next `markYield` or `realizeForLoss` terminates live currencies in registry order until the loss is booked. A termination is final. Until then, sending the missing dollars to the core ends the loss and nothing is terminated.

Claims can wait too. While more than one raw USDC unit is unbooked and the free float (`aU()` less the reservations) is below it, `VifiUSDC` reports nothing claimable to every redeemer. Call `VifiKeeper.markYield()` first, which anyone can do. If `lossMarked` is still false, send `aU() - maxDraw()` raw USDC units to the core, as Step 3, item 2 says.

A caller can also make such a loss: expand a currency, call the permissionless `markYield`, then contract. The raise spends the parked fiat that the pool's capacity is sized from, so the remainder outlives the unwind. On the 100,000 USDC test fixture that round trip cost the caller 2,760.67 USDC and left a remainder of 770.05 USDC [T, audit of #416].

## Quick reference

| | |
|---|---|
| Symptom | `pendingLossSince` is not zero, or the vault refuses with `Vault__LossNotMarked`. |
| Deadline | `pendingLossSince + pendingLossWindow`. The first mark after that time terminates the first live currency in the registry. |
| Ends it | USDC sent to the core for the remainder, a venue recovery, fee income that places it, or a governance termination that covers it. The next `markYield` reads the books: at most the rounding allowance unplaced (2 raw units for each registered currency) ends the record, a loss past the vault claim goes to the raise, and a loss inside the claim is booked against it. |
| A pause | Does not stop the window and does not toll it. A mark past the deadline terminates a currency inside a pause. |
| A venue that keeps going silent | A venue carrying the loss that is silent at a mark once in each window ends the record each time, so the window never lapses and the vault stays refused. A keeper that marks the venue when it answers does not stop this. A recovery of the venue, a USDC top-up or a termination ends it (Step 3, item 4). |

## Step 1: Watch

After every `markYield`, read the record:

1. Read `pendingLossSince` as [read-core-state](read-core-state.md) says. Zero means no loss is pending.
2. Read `pendingLossWindow` from `config.toml` as [read-core-state](read-core-state.md) says. It has no on-chain read.
3. Alert when the first value is not zero, with the deadline: the first value plus the second.
4. Read the remainder: `cast call <MetaVifi> "vaultLiquidity()(uint256,uint256,bool)"` returns `lossMarked` last. It is `false` while more than one raw USDC unit is unbooked. The record and the claim gates use a larger allowance, 2 raw units for each registered currency, so a remainder between the two refuses the vault and opens no record.

A mark that leaves a loss standing past the vault's claim emits `ShortfallUnbooked(shortfall)` once: `markYield` before any raise, and `declareTermination` or `enforceTermination` for the mark before the termination. The figure is the loss standing at that mark, a level and not a flow: while the loss stays unbooked, every later mark reports it again, so never add the figures up. A declared or enforced termination books none of that loss and opens no record, so the event is the only log of it until the next `markYield` books what the terminated currency's take covers. A currency that the raise terminates reports through `Realized` alone.

The raise also emits `Realized(residual, realized, unmet)`. A nonzero `unmet` after a mark is the remainder.

## Step 2: Find the remainder

1. The books less the backing is the remainder: `MetaVifi.aU()` plus `tU()` plus each currency's escrow, less the core's USDC balance and `aycStatus()`'s first value. The test suite's `BackingBound` library has the same sum.
2. Check whether a recovery is coming: `MetaVifi.aycStatus()` lists unreadable venues, and `silentSince` shows a silent one ([read-core-state](read-core-state.md)). A venue that reads silent at a mark counts at its watermark and hides what it lost, so a mark made while it is silent can end the record, and the window starts again when it answers with the loss standing. Read the loss as the books less the backing with the venue's own last value, not as `pendingLossSince` alone. If the venue is silent at a mark again and again, the record restarts at each silence and the window never lapses. Check how often the venue goes silent: read `silentSince` after each mark and note each time it is not zero.

## Step 3: Respond before the deadline

1. If the venue is expected to recover inside the window, do nothing. The next mark after the recovery ends the record.
2. Otherwise send the remainder, in USDC, to the core address. It counts as backing at once and books nothing. `VifiKeeper.markYield()` must follow at once, because the record ends at the next mark, not at the transfer. The sender decides how:
   - **From a Safe:** put `USDC.transfer(<MetaVifi>, <amount>)` and `VifiKeeper.markYield()` in one batch, in that order ([Step 2b](prepare-a-safe-transaction.md#step-2b-hand-built-batch)). **Never send the transfer as a Safe transaction of its own.** Anyone who sees the signatures can submit it inside their own `expansion` callback. The core then takes the transfer as their payment: they get the fiat tokens, the Safe pays, and the loss stays. `markYield` opens its own PoolManager lock, so the batch reverts there and the Safe keeps its USDC. The same rule holds for any account whose signed call another party can submit, such as a smart account behind a relayer.
   - **From an ordinary account that sends its own transaction:** send the transfer, then call `VifiKeeper.markYield()`, which anyone can do.

   Read `pendingLossSince` again. It is zero once the books show at most the allowance unplaced.
3. If the remainder is large, tell the Curator and Guardian before the deadline. They can terminate a currency on their own terms with the steps in [Terminate a currency](terminate-a-currency.md) (pause, co-sign, `declareTermination`, release), which spends that currency's vault take on the loss and avoids a forced termination of the first currency in the registry.
4. If the venue that carries the loss keeps going silent at marks (Step 2), waiting ends nothing, because each silent mark restarts the record. A keeper that marks the venue when it answers does not stop this. Send the remainder as in item 2 once the venue answers and the remainder shows. Or terminate a currency: the Guardian pauses it and then co-signs with `cosignTermination(bytes32)`, and the Curator calls `VifiKeeper.declareTermination(bytes32)` within seven days, while the pause stands. [Terminate a currency](terminate-a-currency.md) lists the steps. A termination is final.

**Confirm:** `pendingLossSince` reads zero and `vaultLiquidity()` returns `lossMarked` true. After a currency has been terminated on the window, the terminating call books nothing more: a second `markYield` books the loss that the terminated currency's take covers. If `lossMarked` is still false after that second mark, a venue may be silent (Step 2): send the remainder to the core as in Step 3.
