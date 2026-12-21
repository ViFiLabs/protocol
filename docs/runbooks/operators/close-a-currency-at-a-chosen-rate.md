# Close a currency at a chosen rate (`terminateAt`)

**For:** the Curator, and the Guardian signers who pause and co-sign.
**You need:** the Curator and Guardian Safes, a block explorer, and `ViFiLens`.
**Checked against:** `feat/546-terminate-at` at `6e069ee4`. Not deployed on any network yet.

## What the rate means

The rate `lockedD` is the number of fiat units a holder hands in for 1 USDC. It is written once, at the close, and never changes. Each holder's claim is their fiat divided by `lockedD`. All holders' claims together are `wF / lockedD`, where `wF` is the fiat users hold. A higher rate pays holders less and the vault more. The rate changes nothing else: the close pulls the vpAMM position, exercises the protocol's parked books at `pR` and cancels the rest the same way at any rate.

## The band

| Rate | What it is | Who carries the close |
|---|---|---|
| Bottom: `pR` | fiat supply / redemption-token supply | the vault pays the most |
| Spot: `pR + rho` | what the first dollar of an exit costs; the rate every other close locks | the vault pays the gap between spot and exit value (KI-14) |
| Top: exit average | `wF` / the redemption tokens an exit of all `wF` buys; what `nav()` books | the vault is paid its NAV mark; holders carry the gap |

Example from the test fixture (NGN, 100k provision, 5% premium, `wF` 20,943,843.78): bottom 1,333.01, spot 1,388.13, top 1,408.55. Claims are 15,711.65, 15,087.85 and 14,869.03 USDC. The vault's NAV falls by 842.62, 218.81 and 0. The band is wider when the pool is thin or the premium is high.

## Which rate to choose

- **Default: the top.** It pays the vault its NAV mark, and it makes an expansion just before the close lose money.
- Choose a lower rate only with a written reason the Guardian signers agree with, for example to restore holders after an exit that moved the rate.
- Never sign a rate near an edge of the band. The Allocator's depth moves can shift the band during the pause, and the call then reverts.

## Steps

1. The Guardian pauses the currency, or the protocol ([emergency pause](../signers/emergency-pause.md)).
2. The Guardian co-signs with `cosignTermination(id)`. The co-sign is valid for 7 days.
3. Read `ViFiLens.terminationBand(id)`. It returns the bottom, the spot, the top, `lossPending` and `venueSilent`.
4. If `lossPending` is true, anyone runs `markYield` or `realizeForLoss`. Then read again.
5. If `venueSilent` is true, wait for the venue to answer, or write its mark down ([write-down](write-down-a-silent-venue.md)). A stale sUSDS rate also counts as silent. Then read again.
6. When both flags are false, pick `lockedD` in WAD inside the band.
7. The Curator Safe calls `VifiKeeper.terminateAt(id, lockedD)` within 7 days of the co-sign ([prepare a Safe transaction](prepare-a-safe-transaction.md)). The call has no delay.
8. Check that the transaction emitted `Terminated(id, lockedD, wF, vaultTake)`, and record the rate and the take.
9. Keep the pause until the team is ready. Holders' `claimFiat` pays at the locked rate once the pause ends.

## When the call reverts

| Error | Cause | What to do |
|---|---|---|
| `Keeper__NotCurator` | the caller is not a Curator | send it from the Curator Safe |
| `Core__NotPaused` | nothing is paused | step 1 |
| `Core__NotCosigned` or `Core__CosignExpired` | no co-sign, or it is 7 days old or more | step 2 |
| `Core__LockedDOutOfBand` | the rate is outside the band; the error gives the band | read the band again, step 6 |
| `Core__TerminateAtLossStands` | a loss past the vault's claim stands | step 4; if it stays, the forced close at spot follows when the loss window ends, and `terminateAt` cannot be used |
| `Core__TerminateAtVenueSilent` | a venue that holds value does not answer | step 5 |

## What this does not cover

- An expansion followed by a public close in the same transaction, or before the pause: `enforceTermination` once a theta close is due, or a forced close after a loss. Those lock at spot. Pause before a theta close comes due.
- With the oracle rate 5% or more above `pR`, every rate in the band still pays an expansion a little (KI-22).
