# Respond to a short struck epoch

**For:** proposers, the engineers who watch the protocol. The Allocator, the Curator and the Guardian act on what you find.
**You need:** an RPC URL for the network, `cast`, and the [deployment record](../../../deployments/) for the `MetaVifi`, `VifiKeeper`, `VifiUSDC` and `ViFiLens` addresses. `MetaVifi` and `VifiUSDC` are proxies: use each proxy, never the logic contract.
**Checked against:** the code at commit `c130a622` (`origin/main`).

A vault epoch is struck when `fulfillEpoch` prices it. The shares of the epoch burn at that moment, and the vault owes the claimants a fixed amount of USDC (the obligation). The claimants take only what the vault has reserved for the epoch from the float. When the float is smaller than the obligation, the epoch is short. It stays short until float reaches the vault. Nothing automatic and nothing permissionless frees the float, and no event announces a short epoch.

No funds are lost at the strike. The claim is fixed at the struck price and is paid in full once float arrives. The cost is the wait, and a loss risk on the unpaid part (see "What the wait risks").

## Quick reference

| | |
|---|---|
| Alert (primary) | `VifiUSDC.fundingShortfall()` is above zero. It returns what the settlement epoch is priced for and not yet funded, in USDC with 6 decimals. It is zero while the epoch is unpriced, fully funded or closed. |
| Alert (secondary) | An `EpochFunded(epoch, assets, paid)` event whose `paid` is below the `obligation` in the `EpochFulfilled` event of the same epoch. Or `outstandingObligationTotal()` above zero while `settlementEpochIndex()` has not changed since the last check. |
| Why it happens | The float that could be reserved was smaller than the struck obligation: a queue larger than the float, up to every holder queued. |
| Who acts | Anyone: `convertExcessHeadroom`, `fund`, a deposit. The Allocator: `pullFromHub`, `removeDepth`. The Guardian and the Curator: a termination. |
| Ends it | Float reaches the vault: a deposit, hub or headroom cash, the Allocator's depth removals, venue yield, or a termination. `fundingShortfall()` reads zero and `settlementEpochIndex()` moves on. |
| A pause | A global pause stops `fund` and `deposit` (`Vault__ProtocolPaused`). `convertExcessHeadroom` and `pullFromHub` still run. `removeDepth` runs too, until an eligible epoch is unpriced. |

## Step 1: Watch

Run these checks at least once a day, and on every `EpochFulfilled` event:

1. `cast call <VifiUSDC> "fundingShortfall()(uint256)"`. Alert when it is not zero.
2. `cast call <VifiUSDC> "settlementEpochIndex()(uint64)"`. Note it. It stays on a short epoch until the epoch is whole.
3. `cast call <VifiUSDC> "outstandingObligationTotal()(uint256)"`. Struck and unpaid claims, including funded claims nobody has collected yet.
4. `cast call <VifiUSDC> "epochAt(uint64)(uint64,uint64,uint256,uint256,uint256,uint256)" <index>`. It returns the cutoff, the eligible time, the shares requested, the price, the obligation and the amount paid.

The events help you find the cause: `RedeemRequest` (sum its `shares` against `totalSupply()`), `EpochOpened` (its `eligibleTime`), `EpochFulfilled` and `EpochFunded`.

## Step 2: Read the cash on hand

1. `cast call <ViFiLens> "unreservedFloat()(uint256)"`. The float the vault can still reserve. The next `fund` call reserves at most this much.
2. `cast call <ViFiLens> "float()(uint256)"`. The core's float (`aU`).
3. For each live currency, read its books with `cast call <ViFiLens> "books(bytes32)(uint256,uint256,uint256,uint256,uint256,uint256)" <id>`. The ids come from `MetaVifi.currencyIds(uint256)`. The first value is the escrow (`sU`) and the second is the hub (`hU`).

## Step 3: The same day

Run these steps in order. Each one is cheap and none of them hurts a holder.

1. Call `MetaVifi.convertExcessHeadroom(id)` for each live currency. Anyone can call it. It moves escrow above `rrMax` times the redemption supply to the hub. It does not reach the float by itself.
2. The Allocator calls `pullFromHub(id, amount)` for each hub that holds cash. This moves hub dollars to the float. Prepare the Safe call as in [Prepare and post a ViFi Safe transaction](prepare-a-safe-transaction.md).
3. Call `VifiUSDC.fund()`. Anyone can call it. It reserves the new float for the settlement epoch. Read `fundingShortfall()` again.

## Step 4: Each week

The Allocator removes pool depth, one call per cooldown:

1. Call `VifiKeeper.removeDepth(id, rOut)`. It turns redemption tokens into hub dollars. Three limits apply: one call per seven days for both depth directions (`Core__DepthCooldown`), a NAV move of at most 10 bps of the vault's NAV (`Core__DepthNavExceeded`), and a fall of at most 25 bps in the currency's full-exit redemption-token quote (`Core__ExitImpactTooHigh`). In the triage runs the 25 bps limit was the one that bound.
2. The Allocator calls `pullFromHub(id, amount)` for the dollars it freed. Anyone then calls `VifiUSDC.fund()`.
3. `removeDepth` reverts with `Core__DepthDuringEligibleEpoch` while any eligible epoch is unpriced. Once the short epoch is struck it works again. If a later epoch has become eligible, nobody can price it until the short epoch is whole, so the depth doors stay shut until a deposit or a termination funds the short one.

This path is slow. In the triage fixture (one currency with a provision of 100,000 USDC, a sole holder who queued all 200,000 shares, 89,615.68 USDC unpaid after the first claim), the same-day steps freed 25,000 USDC. After that the unpaid part fell to 53,761.23 USDC after week 1, 25,640.71 after week 8 and 10,619.84 after week 40 [T, Olympix re-run triage]. The fixture used a one-day cooldown and a two-day epoch, and the weekly cooldown of `removeDepth` is a contract constant. Part of the escrow never leaves while the currency is live, because it backs the vFiat in circulation (in the fixture, the Issuer's ssAMM position, about 10,000 USDC). Expect a floor and do not plan on this path alone.

## Step 5: Invite a deposit

A deposit pays the claimant fastest. `deposit` funds the settlement epoch from the new cash in the same call, and the claimant can then `redeem`. In the triage fixture one deposit of 100,000 USDC paid the sole holder 89,615.68 USDC more in one block [T, Olympix re-run triage]. The depositor pays the entry fee.

Tell the team that the vault is open for deposits and by how much the epoch is short. The vault refuses deposits while its gate is shut, for example while a theta breach is on record or a pending loss stands (see [Respond to a shut share gate](respond-to-a-shut-share-gate.md) and [Respond to a pending loss](respond-to-a-pending-loss.md)).

## Step 6: When to terminate a currency

A termination frees float at once, and the termination is final. No automatic or permissionless trigger exists, and none must be built: any holder could queue a large amount and force a termination.

1. The Curator and the Guardian choose a threshold: how much of the obligation may stay unpaid, and for how long, before they terminate. This page names no figure, because none is ruled.
2. Pick the live currency whose vault take is largest. The take is the vault's fee book (`qU`), the hub (`hU`) and the escrow released above the holders' claim, and it goes to the float. Read the books in Step 2. [A: the currency with the most equity is the best candidate; this is a guide, not a rule.]
3. Follow [Terminate a currency](terminate-a-currency.md). The Guardian pauses the currency first, and only then co-signs with `cosignTermination(bytes32)`. The co-sign is valid for seven days.
4. The Curator calls `VifiKeeper.declareTermination(bytes32)` within those seven days, while the pause still stands. The Curator delay does not apply. The Guardian releases the pause after the termination.
5. Call `VifiUSDC.fund()`, then read `fundingShortfall()`.

Escrow behind the holders' vFiat stays with the holders. If vFiat circulates, the take is smaller than the escrow you read.

## Step 7: Before each epoch is struck

The Allocator has little time once an epoch is eligible, because the depth doors close then. Check the queue when each epoch opens, so the Allocator can use the cooldown window:

1. Read `eligibleTime` from the `EpochOpened` event.
2. Sum the `shares` of the `RedeemRequest` events for that epoch. Convert them with `cast call <VifiUSDC> "convertToAssets(uint256)(uint256)" <shares>`.
3. Compare the result with `unreservedFloat()` from Step 2.
4. When the queue is larger than the float, tell the Allocator at once. The Allocator can run `removeDepth` once per cooldown before `eligibleTime`. At launch timing (a cooldown of 7 days and an epoch of 14 days) that is about one to two calls [A: estimate from the triage, not run].

## What the wait risks

1. **A venue loss on the unpaid part.** The funded part of the obligation is safe, because reserved cash never absorbs a loss. The unpaid part is not. A venue loss after the strike lowers the NAV behind it, and the claimants carry it, since the struck obligation is senior to the shares. When every holder has queued, no shares are left to take the loss first. In a triage run with 100,000 USDC deployed to Morpho Prime, a venue loss of about 10,003 USDC (10%) left the NAV 9,503.06 USDC short of the struck obligation of 199,649.98 USDC, so the unpaid claim could not be paid in full [T, Olympix re-run triage]. The shortfall is about the loss less the 500.38 USDC manager fee queued behind the claim.
2. **Equity with no owner.** While the share supply is zero and a currency is live, fees and venue gain booked to the vault stay with the vault's virtual shares. The next depositor buys at a price that holds them and owns none of it. No claim is lost. [Section 8 of `AUDIT_READINESS.md`](../../../AUDIT_READINESS.md) states this.

**Confirm:** `fundingShortfall()` reads zero and `settlementEpochIndex()` has moved past the struck epoch. Each claimant can then `redeem` the rest of its claim.
