# Write down or remove a silent yield venue

**For:** proposers, the engineers who build the Curator Safe's transactions.
**You need:** the same setup as [Prepare and post a ViFi Safe transaction](prepare-a-safe-transaction.md), the venue's address, and the evidence for the value you will state.
**Checked against:** the branch that adds `writeDown`, before its release tag.

A silent venue is one whose value read reverts, or whose price time is stale or in the future. The core holds it at its watermark, the last value it booked. The vault's price doors and the core's `claimFiat` and `claimRent` close for the venue's `freezeWindow`, counted from the first mark that saw the silence (the stamp). After the window the doors reopen with the venue still counted at its watermark. If the venue is dead, that counts money that does not exist. A write-down is admitted one day before the window ends, so it can land while the doors are still shut.

## Quick reference

| | |
|---|---|
| Who | The Curator Safe, through the Curator execution delay. Read the delay from the live Curator role (Step 3), not from this page or `config.toml`. `VifiGovernance` caps it at 3 days (`MAX_CURATOR_DELAY`). The Guardian can cancel a scheduled call. |
| Write down | `VifiKeeper.writeDown(venue, w, evidence)`. `w` is the USDC (6 decimals) the whole position can still be turned into, from 0 to just below the watermark. `evidence` is a hash of the basis for `w`. |
| When it works | The venue is listed, `w` is below the watermark, a mark has stamped the silence, `silentSince + freezeWindow - 1 day` has passed (`WRITE_DOWN_LEAD`), and the venue is still not trusted when the call runs. Otherwise it reverts. A `w` equal to the watermark reverts `AYC__WriteDownNotBelowWatermark`. |
| Doors | `fulfillEpoch`, `deposit`, `mint`, `claimFiat` and `claimRent` stay shut until `silentSince + freezeWindow` while the venue is counted above 0. The vault doors revert `AYC__VenueFrozen`; the two claim doors revert `Core__ClaimWaitsForFrozenVenue`, for holders of a terminated currency and for Guarantors of any currency, even when the silence has cost nothing. They shut with the silence, before a mark stamps it, and the window starts only at the stamp, which anyone can send with `VifiKeeper.markYield()`. A write-down to a `w` above 0 leaves them shut to the end of the window. A write-down to 0 leaves nothing at the venue to price, so they open at once. |
| Remove | `MetaVifi.forceDelistAdapter(venue)` removes a venue whose watermark is 0 with no call to the venue, once its window has ended. |
| Recover | `MetaVifi.recoverRetiredVenue(venue)` redeems what a retired or force-delisted adapter still holds into the core as idle USDC. It books nothing: a loss the books took is final, so the USDC is slack. |
| Never | List a retired or force-delisted address again. `listAdapter` refuses it for good. |

## Step 1: Decide whether the venue is dead or only stale

1. Check the cause. A stopped sUSDS rate relay is not a loss: the next relay of Sky's rate makes the venue read trusted again. Do not write down. See [A sUSDS rate that is not relayed](#a-susds-rate-that-is-not-relayed) below.
2. If the venue is paused or upgrading with funds intact, wait, or write down a small part.
3. If the venue was hacked or is insolvent, take `w` from the post-mortem, the recovery plan or the share token's market price. With no code, `w` is 0.
4. When unsure, state the lower value. A value too high keeps phantom value in the vault's price, and nothing on chain corrects it. A value too low comes back as a gain when the venue answers.
5. Check that the venue is silent and not a trusted zero. A venue that answers a valuation of zero while the core still holds a basis in it (a vault that lost all its assets) is not silent: no mark stamps it while it answers, so the write-down reverts `AYC__SilenceNotMarked` and `markYield` does not change that. Its watermark can stay above the rounding reserve, and then it falls only when a later loss on another venue or a raise lowers it. The Curator closes the venue with `stepAdapterCap` to zero, and `delistAdapter` retires it once its watermark is at most the rounding reserve ([`AUDIT_READINESS.md`](../../../AUDIT_READINESS.md) section 8, the retired-venue entry).

## Step 2: Choose `w` against the last trusted read

A fall that unrecognized gain (slack) covered leaves the watermark above the venue's last trusted read. While the venue is silent, that gap counts as backing, so a later real loss on another venue, up to the gap, is absorbed and never booked.

1. Read the venue's last trusted value, and the watermark with `aycMarked(venue)`.
2. If the watermark is above the last trusted read, write down to at most that read. A write-down to the last read removes the gap, and a later loss on another venue books at once.

## Step 3: Schedule the write-down for the day it is admitted

The write-down is admitted from `opensAt = silentSince + freezeWindow - 1 day` (`WRITE_DOWN_LEAD`). The doors reopen at `endsAt = opensAt + 1 day`. `silentSince` is the venue's stamp, read from storage as [read-core-state](read-core-state.md) says, and `freezeWindow` is the venue's admission row, read with `MetaVifi.admissionParams(venue)`. A write-down that lands from `opensAt` moves the watermark while the doors are shut, so no price is struck at the old watermark. A listing refuses a window below 4 days (`MAX_CURATOR_DELAY` plus the one-day lead), so a venue stays frozen at least 3 days before a write-down can land, and a schedule posted in the block of the stamp is valid at `opensAt` at any Curator delay.

Do not schedule with the default timing. An operation scheduled with the default `when` becomes valid when the delay has passed and expires one day later (`VifiGovernance.expiration()`). With a 7-day window and a 3-day delay, an operation posted at the stamp is valid on day 3 and expired on day 4, long before the window ends. Set `when` to `opensAt`. The operation is then executable from `opensAt` to `endsAt`.

1. Read `silentSince(venue)` as [read-core-state](read-core-state.md) says. A value of 0 means no mark has found the silence yet: call `markYield` on the keeper, which anyone can do, and read it again. The write-down reverts `AYC__SilenceNotMarked` until a mark has stamped it. Do not take the time from `AdapterUnreadable` logs: a payout emits that event too and does not stamp. The value is the stamp, in unix seconds.
2. Read the Curator execution delay from the live role: call `VifiGovernance.getAccess(1, curatorSafe)` (role id 1 is `CURATOR_ROLE`) and take `currentDelay`, in seconds. Do not take it from `config.toml` or from a number written down earlier. The file only sets the delay at genesis, and the Owner can change it afterwards. A schedule uses the delay in force when it is posted. If `effect` is not 0 and is still in the future, a change is pending: the delay becomes `pendingDelay` at `effect`, and `pendingDelay` can be 0, which makes the role immediate then (`schedule` reverts from that time). Plan the timing for both values. A `currentDelay` of 0 means the role is immediate now: go to item 7.
3. Read `freezeWindow` from `MetaVifi.admissionParams(venue)`. Work out `opensAt = silentSince + freezeWindow - 86,400` and `endsAt = opensAt + 86,400`. If `opensAt` is at least `currentDelay` from now, schedule with `when = opensAt`. If it is not, the schedule is late: `schedule` accepts no `when` before now plus `currentDelay`. The write-down then lands before the doors reopen only if now plus `currentDelay` is before `endsAt`. If it is not, go to "When the delay leaves no room" below.
4. Build the call: `VifiKeeper.writeDown(venue, w, evidence)`. On a chain with a Curator delay, a direct simulation as the Curator Safe reverts `Keeper__NotAuthorized` before the core runs, because the call is not immediate, and a simulation from the `VifiGovernance` address fails for the same reason outside `execute`. The getters in steps 1 to 3 give the timing instead. Simulate the `execute` transaction in Safe{Wallet} once it can run.
5. Post the schedule transaction through `VifiGovernance.schedule(keeper, data, opensAt)`, with the signers' request message, as for every delayed Curator action. The third argument is `when`, not zero: `opensAt`, or now plus `currentDelay` when that is later.
6. Execute it between `opensAt` and `endsAt`. Before `opensAt` the call reverts `AccessManagerNotReady`.
7. When `currentDelay` is 0 (a chain whose Owner Safe has not set the Curator delay yet), `schedule` reverts. Call `VifiKeeper.writeDown` directly from the Curator Safe between `opensAt` and `endsAt`.

The write-down books `watermark - w` through the same stages as a mark: unrecognized gain, then the float, then each currency's hub, fee share and headroom. A loss past that escalates into the forced realization. The watermark becomes `w` and the venue stays listed. A later write-down can go lower, never higher.

### When the delay leaves no room

If the schedule is posted late, the operation cannot be valid at `opensAt`. It becomes valid when `currentDelay` (Step 3, item 2) has run, which can be at or after `endsAt`, when the doors have reopened. At the longest delay of 3 days and the shortest window of 4 days, that is a schedule posted a day or more after the stamp. A shorter live delay leaves more room, so work the check out from the delay you read and not from the cap. Close the doors yourself for that time:

1. The Guardian pauses the core globally before `endsAt`: `MetaVifi.pause(true, 0x0, duration)`, as in [Emergency pause](../signers/emergency-pause.md). The pause shuts `fulfillEpoch`, `deposit` and `mint`. It does not stop `writeDown`, `forceDelistAdapter` or `recoverRetiredVenue`.
2. The Curator executes the write-down.
3. The Guardian ends the pause: `MetaVifi.pause(true, 0x0, 0)`.

A listing refuses a window below 4 days, so this case arises only when a schedule is posted late.

## Step 4: If the venue answers again

The core keeps no record of what a write-down took out: the loss is final. A venue that stays listed and answers again is read like any venue. A trusted mark books what it reads above its lowered watermark as an ordinary gain, to the live currencies' headroom, against the slack that mark finds. The gain follows the venue's gain rate bound like any other: one mark books at most the larger of the watermark and the adapter's principal, times `maxGainRateBps`, for the time since the venue's last mark, counted up to 7 days, over 365 days. A recovery of 30,000 USDC on a 50,000 USDC base at the launch rate of 2,000 bps books about 10,000 USDC a year, and the rest stays unbooked in the venue until later marks. Read `maxGainRateBps` from `MetaVifi.admissionParams(venue)`. To predict the schedule, read the venue's clock from the core's storage with `eth_getStorageAt` at `keccak256(abi.encode(venue, uint256(0xae3e783c6dfcafec82203db0b844b9ab5176768ab4cfc0531347f54e475ecb00) + 1))`; the core has no getter for it. A payout that pulls from the venue above its lowered watermark carries that gain to the pending gain. The next mark books the pending gain whole, outside the rate bound, because it is USDC that arrived and not a valuation, as far as slack allows.

## Step 5: A second silence with no freeze (a stale stamp)

A venue that answers again and goes silent again keeps its first stamp if no mark ran while it answered. If that stamp is older than the venue's `freezeWindow`, the second silence has no freeze: the doors stay open and the vault prices the venue at its watermark at once. A read does not clear the stamp. A mark that reads the venue trusted does, and so does a deposit into it.

1. Run a keeper bot. The bot watches every venue that has a silence stamp (`silentSince != 0`) and calls the permissionless `VifiKeeper.markYield()` as soon as that venue reads trusted again. That clears the stamp, and a later silence gets a full freeze window. The bot reads `silentSince(venue)` for each listed venue, as [read-core-state](read-core-state.md) says. A venue with `silentSince != 0` that `aycStatus()` does not list as unreadable reads trusted again: the bot sends `markYield()` and reads `silentSince(venue)` again, which must be 0.
2. The doors are open on a venue's old watermark only when all four of these hold. The Guardian pauses the core globally at once when they do: `MetaVifi.pause(true, 0x0, duration)`. This closes the vault's doors and does not stop the write-down.
   1. `aycStatus()` lists the venue as unreadable.
   2. `silentSince(venue)` is not 0.
   3. `silentSince(venue) + freezeWindow` is already in the past (`freezeWindow` from `admissionParams(venue)`).
   4. No write-down has landed for this silence: the venue has no `AdapterWrittenDown` log with a block time at or after `silentSince(venue)`, and `aycMarked(venue)` is above 0. A write-down needs the stamp to be at least three days old, so a log after the stamp belongs to this silence.

   Two states look like this but need no pause. With `silentSince(venue) == 0` the doors are shut, not open, because no mark has found the silence yet: send `markYield()` (item 1) so that a mark stamps it. A venue already written down for this silence is priced at the Curator's value after `endsAt`, so the doors hold no old watermark. A second write-down to the same value reverts `AYC__WriteDownNotBelowWatermark`, so do not pause to wait for one.
3. The Curator writes the venue down (Step 3). The write-down is admitted at once, because the stamp is older than the window. If the Curator delay is not 0, the operation still waits the delay, so set the pause duration longer than the `currentDelay` you read in Step 3, item 2.
4. The Guardian ends the pause: `MetaVifi.pause(true, 0x0, 0)`.

## Step 6: Remove a venue that stays dead

1. Write the venue down to 0 (steps 1 to 3).
2. Wait for the window to be over and the watermark to read 0.
3. Call `MetaVifi.forceDelistAdapter(venue)` from the Curator Safe. It needs no answer from the venue, so a venue that reverts, burns its gas or has no code cannot block it.
4. The address is retired for good. To use a replacement venue, list a new adapter address.

## Step 7: Recover what a removed venue still holds

If a removed venue's adapter pays again, the Curator calls `MetaVifi.recoverRetiredVenue(venue)`. The call takes no amount. It asks the adapter for its whole value in one pull, so an adapter that can pay only part makes the call revert. Call again when it can pay in full.

A loss the books took, through slack, the Vault's claim or a raise, is final, and the core keeps no record of it as owed. What comes back is idle USDC in the core and nothing more. The recovery books nothing and adds nothing to the pending gain, and no mark credits it to a currency. The USDC is slack: backing outside `nav()` that absorbs later losses and lets later gains from other venues book. Do not expect the recovered amount to show in `nav()` or to restore the currencies' headroom. A second call, or USDC sent to the adapter since, lands the same way.

## A sUSDS rate that is not relayed

The sUSDS venue's price time is `getRho()` on the rate provider that PSM3 names (`rateProvider()`): the time of the last relay of Sky's savings rate to Base. Relays came about every 14 days when they were last read (see `config.toml`). Only an account that Sky authorises on the provider can relay, so the Curator and the proposers cannot. The venue's value is still priced from the last relayed rate and extended by time, so a late relay is not a loss.

1. Watch for `AdapterPriceAging(adapter, age, maxAge)`, which every mark emits for a trusted venue once its price age reaches 70% of `maxAge`. For sUSDS, listed with a `maxAge` of 30 days, that is 21 days after the last relay, a week later than the normal cadence. Read `getRho()` on the rate provider and compare it with the block time. If no relay has come, ask Sky's relayers for one. Do not write the venue down.
2. If no relay comes by `maxAge`, the venue reads silent: the vault's `deposit`, `mint` and `fulfillEpoch` revert `AYC__VenueFrozen`, `claimFiat` and `claimRent` revert `Core__ClaimWaitsForFrozenVenue` (a delay with no loss stops every Guarantor's rent claim and every holder claim too), and the venue stays counted at its watermark. Send `VifiKeeper.markYield()` at once: the window starts at the stamp it writes, and until then the doors stay shut with no end. The sUSDS freeze window is 4 days, the shortest the core admits, counted from the first mark that saw the silence (`silentSince`). Claims on an epoch that is already priced keep their price and stay open.
3. A relay reopens the doors at once, whatever is left of the window. Send `VifiKeeper.markYield()` after it, which anyone can do, and read `silentSince(venue)`, which must be 0 (Step 5, item 1).
4. With no relay at all, the doors reopen when the window ends, with the venue counted at its watermark, the last value the core booked, which leaves out the yield accrued since. The write-down door opens one day before the window ends (3 days after the stamp). A late relay is no reason to use it. Pause the vault's doors only as Step 5 says.
