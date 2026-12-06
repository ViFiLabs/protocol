# Post the OTC desk's door prices

**For:** proposers, the engineers who build the Allocator Safe's and the Curator Safe's transactions.
**You need:** the same setup as [Prepare and post a ViFi Safe transaction](prepare-a-safe-transaction.md), and the currency's id.
**Checked against:** the branch that bounds the door prices and capacity in the setters (protocol issue 415), before its release tag.

The OTC desk sells parked fiat tokens through its forward door and buys them back through its reverse door. Each door opens while the street price is at or above its posted price. The Allocator posts both prices with `setOtcPrices`, and the Curator sets the parked-fiat floor with `setOtcFloors`. The setters refuse a post outside three limits. A fill reads none of them.

## Quick reference

| | |
|---|---|
| Post | `MetaVifi.setOtcPrices(id, pFwd, pRev)`, Allocator Safe, no delay. Prices are fiat per USD, 18 decimals. Zero turns a door off. A zero post is always allowed. |
| Reverse price floor | `pRev >= ceilDiv((rate + premium) * (1e18 - 4 * gamma), 1e18)`. `rate` is `OracleGate.rate(id)`. `premium` and `gamma` are in `MetaVifi.currency(id)`. At 20 bps this is 99.2% of `rate + premium`. |
| Fee floor | `gamma` must be at least 20 bps (`0.002e18`) for any non-zero post. |
| Capacity cap | 25% of `currency(id).provision`. The forward capacity is the parked fiat above `floorZF`, valued at `genesisOr + premium`. The reverse capacity is the hub, `currency(id).hU`. |
| Fresh rate | A non-zero post reverts while `isStale(id)` or `isPending(id)` is true on the rate source. |
| Forward price | Has no reference floor. It must be at least half the live street price. |

## Step 1: Check the state

1. Read `isStale(id)` and `isPending(id)` on the OracleGate. Both must be false. A pending print stays pending until someone calls the permissionless `OracleGate.poke`.
2. Read `currency(id)`: `gamma`, `premium`, `provision`, `hU`, `zF`, `genesisOr`. Read `otc(id)` for the floors.

## Step 2: Fit the capacity

1. Reverse door: if `hU` is above 25% of `provision`, pull the excess back to the float with `pullFromHub` first. Forward fills add to the hub, so repeat this before each new reverse post.
2. Forward door: if the parked fiat above `floorZF` is worth more than 25% of `provision`, the Curator Safe raises `floorZF` with `setOtcFloors` first. The default floor of zero usually leaves more than the cap.
3. While the forward price is posted, `setOtcFloors` is held to the same cap. While the reverse price is posted, `pushToHub` is held to the same cap on the hub. Pulling the hub and raising the floor are never refused.

## Step 3: Choose the prices

1. Compute the reverse floor from the formula above, from the rate the core serves now. Round the price up.
2. Post at or above the floor. A reverse price at the street level can sit below the floor when the live premium has fallen well under the registered one. The door then stays unposted until the pool recovers or the rate falls.
3. Do not follow the live street price down. The floor does not move with the pool, so a post at a pushed street price is refused.

## Step 4: Re-post after a rate print

The limits bind at the post, not at the fill. A reverse price posted before a rate rise stays recorded, and sits below the new floor. Re-post it after each print that raises the rate. A post of the old price reverts `Core__OtcReverseBelowReference(pRev, minPRev)`.

## Reverts

| Error | Meaning | Action |
|---|---|---|
| `Core__OtcFeeTooLow(gamma, minGamma)` | The currency's fee is under 20 bps. | Leave the desk off. |
| `Core__OtcRateNotUsable()` | The rate is stale or a print is pending. | Wait for `poke`, or for a fresh print. Post zero to turn the desk off. |
| `Core__OtcPriceTooLow(price, minPrice)` | The price is under half the live street price. | Check the unit. A price in 6 decimals is refused. |
| `Core__OtcReverseBelowReference(pRev, minPRev)` | The reverse price is under the floor. | Post at or above `minPRev`. |
| `Core__OtcForwardCapacityTooHigh(capacity, maxCapacity)` | The forward capacity is over the cap, USDC 6 decimals. | The Curator raises `floorZF`. |
| `Core__OtcHubTooHigh(hub, maxHub)` | The hub is over the cap, USDC 6 decimals. | `pullFromHub` the excess. |
