# Write down or remove a silent yield venue

**For:** proposers, the engineers who build the Curator Safe's transactions.
**You need:** the same setup as [Prepare and post a ViFi Safe transaction](prepare-a-safe-transaction.md), the venue's address, and the evidence for the value you will state.
**Checked against:** the branch that adds `writeDown`, before its release tag.

A silent venue is one whose value read reverts, or whose price time is stale or in the future. The core holds it at its watermark, the last value it booked. The vault's price doors close for the venue's `freezeWindow`, counted from the first mark that saw the silence. After the window the doors reopen with the venue still counted at its watermark. If the venue is dead, that counts money that does not exist.

## Quick reference

| | |
|---|---|
| Who | The Curator Safe, through the Curator execution delay (at most 3 days, `MAX_CURATOR_DELAY`). The Guardian can cancel a scheduled call. |
| Write down | `VifiKeeper.writeDown(venue, w, evidence)`. `w` is the USDC (6 decimals) the whole position can still be turned into, from 0 to the watermark. `evidence` is a hash of the basis for `w`. |
| When it works | The venue is listed, `w` is not above the watermark, a mark has stamped the silence, `silentSince + freezeWindow` has passed, and the venue is still not trusted when the call runs. Otherwise it reverts. |
| Remove | `MetaVifi.forceDelistAdapter(venue)` removes a venue whose watermark is 0 with no call to the venue. |
| Recover | `MetaVifi.recoverRetiredVenue(venue)` redeems what a retired or force-delisted adapter still holds. |
| Never | List a retired or force-delisted address again. `listAdapter` refuses it for good. |

## Step 1: Decide whether the venue is dead or only stale

1. Check the cause. A stopped sUSDS rate relay is not a loss: relay a fresh rate and the venue reads trusted again. Do not write down.
2. If the venue is paused or upgrading with funds intact, wait, or write down a small part.
3. If the venue was hacked or is insolvent, take `w` from the post-mortem, the recovery plan or the share token's market price. With no code, `w` is 0.
4. When unsure, state the lower value. A value too high keeps phantom value in the vault's price, and nothing on chain corrects it. A value too low comes back as a gain when the venue answers.

## Step 2: Choose `w` against the last trusted read

A fall that unrecognized gain (slack) covered leaves the watermark above the venue's last trusted read. While the venue is silent, that gap counts as backing, so a later real loss on another venue, up to the gap, is absorbed and never booked.

1. Read the venue's last trusted value, and the watermark with `aycMarked(venue)`.
2. If the watermark is above the last trusted read, write down to at most that read. A write-down to the last read removes the gap, and a later loss on another venue books at once.

## Step 3: Schedule when the silence starts

The doors reopen when the freeze window ends, and the Curator delay is at most 3 days, which is also the shortest window a listing admits. Schedule the write-down as soon as a mark has stamped the silence, so it lands when the window ends and no price is struck at the watermark in between.

1. Call `markYield` on the keeper if no mark has seen the silence. The write-down reverts `AYC__SilenceNotMarked` until one has.
2. Build the call: `VifiKeeper.writeDown(venue, w, evidence)`. Simulate it as the Curator Safe after the window has passed.
3. Post the schedule transaction through `VifiGovernance.schedule`, with the signers' request message, as for every delayed Curator action.
4. Execute it after the delay. It reverts `AYC__FreezeNotOver(venue, endsAt)` before the window ends.

The write-down books `watermark - w` through the same stages as a mark: unrecognized gain, then the float, then each currency's hub, fee share and headroom. A loss past that escalates into the forced realization. The watermark becomes `w` and the venue stays listed. A later write-down can go lower, never higher.

## Step 4: If the venue answers again

A trusted mark books a recovery back to the live currencies' headroom, up to the written-down amount, and lowers that amount. The read of `writtenDown(venue)` shows what is outstanding.

## Step 5: Remove a venue that stays dead

1. Write the venue down to 0 (steps 1 to 3).
2. Wait for the window to be over and the watermark to read 0.
3. Call `MetaVifi.forceDelistAdapter(venue)` from the Curator Safe. It needs no answer from the venue, so a venue that reverts, burns its gas or has no code cannot block it.
4. The address is retired for good. To use a replacement venue, list a new adapter address.

## Step 6: Recover what a removed venue still holds

If a removed venue's adapter pays again, the Curator calls `MetaVifi.recoverRetiredVenue(venue)`. It redeems the adapter's position to the core. It books back only the amount stored when the venue left, and only once. Anything above that stays as idle USDC and is not booked as gain.
