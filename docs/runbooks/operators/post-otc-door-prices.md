# Post the OTC desk's door prices

**For:** proposers, the engineers who build the Allocator Safe's and the Curator Safe's transactions.
**You need:** the same setup as [Prepare and post a ViFi Safe transaction](prepare-a-safe-transaction.md), and the currency's id.
**Checked against:** the branch that bounds the door prices and capacity in the setters (protocol issue 415), before its release tag.

The OTC desk sells parked fiat tokens through its forward door and buys them back through its reverse door. Each door opens while the street price is at or above its posted price. The Allocator posts both prices with `setOtcPrices`, and the Curator sets the parked-fiat floor with `setOtcFloors`. The setters refuse a post outside three limits. A fill reads none of the three.

## Quick reference

| | |
|---|---|
| Post | `MetaVifi.setOtcPrices(id, pFwd, pRev)`, Allocator Safe, no delay. Prices are fiat per USD, 18 decimals. Zero turns a door off. A post of `(0, 0)` is always allowed. |
| Reverse price floor | `pRev >= ceilDiv((rate + premium) * (1e18 - 4 * gamma), 1e18)`. `rate` is `OracleGate.rate(id)`. `premium` and `gamma` are in `MetaVifi.currency(id)`. At 20 bps this is 99.2% of `rate + premium`. |
| Fee floor | `gamma` must be at least 20 bps (`0.002e18`) for any non-zero post. |
| Capacity cap | 25% of `currency(id).provision`. The forward capacity is the parked fiat above `floorZF`, valued at `genesisOr + premium`, the street price the currency opened at. The reverse capacity is the hub, `currency(id).hU`. |
| Fresh rate | A non-zero post reverts while `isStale(id)` or `isPending(id)` is true on the rate source. |
| Forward price | Has no reference floor. It must be at least half the live street price. |
| Calls held to the cap | While the forward price is posted: `setOtcFloors` and `addDepth` (when it raises the parked fiat). While the reverse price is posted: `pushToHub` and `removeDepth` (when it adds to the hub). `pullFromHub` is never refused. |

## Before the first post on a network

The desk ships off. Do this section once before the first non-zero post, and again when the planned prices, hub, `floorZF` or fee go outside the values that were tested. A post of `(0, 0)` never needs it.

With the desk on, a redeemer with a queued withdrawal can buy from the desk, call `fulfillEpoch` and sell back. The share price rises a little for that epoch, and the LPs who stay pay. This gain was accepted only for the settings that were tested ([section 8 of `AUDIT_READINESS.md`](../../../AUDIT_READINESS.md)): a hub of 25% of the provision, and both prices at 99.2% of the opening street price.

1. Give the protocol engineers the planned `pFwd`, `pRev`, hub, `floorZF`, `gamma` and the expected size of the withdrawal queue.
2. They run the epoch trade on a fork of the network with those values: buy, `fulfillEpoch`, sell back, over a range of trade sizes. The earlier tests are not in the repository, so they write this test again.
3. Compare the largest gain with the queue. In the earlier tests it stayed below 5 bps of the queue: 1,775 USDC on a 4,000,000 USDC queue.
4. If the gain is larger than 5 bps of the queue, leave the desk off and tell the owner.
5. If it is not, record the values and the result with the Safe transaction, and get the owner's approval before the Allocator signs the first post.

## Step 1: Check the state

1. Read `isStale(id)` and `isPending(id)` on the OracleGate. Both must be false. A pending print stays pending until someone calls the permissionless `OracleGate.poke`.
2. Read `currency(id)`: `gamma`, `premium`, `provision`, `hU`, `zF`, `genesisOr`. Read the floors and the posted prices from storage: see [Read values the core has no getter for](read-core-state.md).

## Step 2: Fit the capacity, with a margin

1. Reverse door: if `hU` is above 25% of `provision`, pull the excess back to the float with `pullFromHub`. Pull a little more than the excess. A small forward fill adds to the hub, and anyone can make one, so a hub fitted to the exact edge can make a pre-signed re-post revert.
2. Forward door: if the parked fiat above `floorZF`, at the opening street price, is worth more than 25% of `provision`, the Curator Safe raises `floorZF` with `setOtcFloors` first. Leave a margin here too: a small reverse fill adds to the parked fiat. The default floor of zero usually leaves more than the cap. The Curator acts behind the Curator delay, which is up to 3 days, so plan the floor with room.
3. Put the `pullFromHub` and the post in one Safe transaction, so nothing fills between them.
4. The capacity is valued at the opening street price. After a fall of the rate the same parked fiat is worth more in live dollars (about 31% of the provision after a 20% fall), and after a rise less. Leave more margin after a fall.

## Step 3: Choose the prices

1. Compute the reverse floor from the formula above, from the rate the core serves now. Round the price up.
2. Post at or above the floor. A reverse price at the street level can sit below the floor when the live premium has fallen well under the registered one. The reverse door then stays unposted until the pool recovers or the rate falls.
3. Do not follow the live street price down. The floor does not move with the pool, so a post at a pushed street price is refused.
4. Every non-zero post checks the cap of each door it posts. When only the reverse price changes and the forward capacity has drifted over the cap, post `(0, pRev)`. The forward check runs only for a non-zero forward price, so the post goes through and the forward door stays off until the Curator fixes the floor.

## Step 4: Re-post after a rate print

The reverse floor binds at the post, not at the fill. A reverse price posted before a rate rise stays recorded, and sits below the new floor. Re-post it after each print that raises the rate, with Step 2's margin. A post of the old price reverts `Core__OtcReverseBelowReference(pRev, minPRev)`.

## Step 5: Change the hub or the depth while a door is posted

The hub also funds `addDepth` and the defend call, and `removeDepth` adds to it. The caps hold `pushToHub`, `addDepth` and `removeDepth` while the matching door is posted, so build the batch in this order:

1. Turn the matching door off in the same Safe transaction, before the call. Post `(pFwd, 0)` before `pushToHub` or `removeDepth`, and `(0, pRev)` before `addDepth`. A non-zero post needs a fresh rate and the capacity of the door it keeps to be inside the cap. When it is not, post `(0, 0)`, which is always allowed, even with a stale rate.
2. Run the call: `pushToHub`, `removeDepth`, `addDepth`, or the defend call. A defend is time-critical, so do not wait for the caps.
3. Fit the capacity as in Step 2, then post the doors again. The reverse price is refused while the hub is above the cap, so pull the excess first.

These movers can take the desk past the cap after a post, and nothing refuses them: forward fills (the hub), reverse fills (the parked fiat), `convertExcessHeadroom` (the hub), and forced loss realization. Re-fit at the next post.

## Reverts

| Error | Meaning | Action |
|---|---|---|
| `Core__OtcFeeTooLow(gamma, minGamma)` | The currency's fee is under 20 bps. | Leave the desk off. |
| `Core__OtcRateNotUsable()` | The rate is stale or a print is pending. | Wait for `poke`, or for a fresh print. Post `(0, 0)` to turn the desk off. |
| `Core__OtcPriceTooLow(price, minPrice)` | The price is under half the live street price. | Check the unit. A price in 6 decimals is refused. |
| `Core__OtcReverseBelowReference(pRev, minPRev)` | The reverse price is under the floor. | Post at or above `minPRev`. |
| `Core__OtcForwardCapacityTooHigh(capacity, maxCapacity)` | The forward capacity is over the cap, USDC 6 decimals. From `setOtcPrices`, `setOtcFloors` or `addDepth`. | The Curator raises `floorZF`, or post `(0, pRev)`. |
| `Core__OtcHubTooHigh(hub, maxHub)` | The hub is over the cap, USDC 6 decimals. From `setOtcPrices`, `pushToHub` or `removeDepth`. | `pullFromHub` the excess, or turn the reverse door off first. |
