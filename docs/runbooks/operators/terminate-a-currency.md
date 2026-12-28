# Terminate a currency

**For:** proposers, and the signers on the Guardian and Curator Safes. The Curator and the Guardian decide any termination.
**You need:** an RPC URL for the network, `cast`, and the [deployment record](../../../deployments/) for the `MetaVifi` and `VifiKeeper` addresses. `MetaVifi` is the proxy, never the logic contract.
**Checked against:** the code at commit `be0b599d` (`origin/main`).

Use this page for every termination that governance makes. A termination locks the claim rate at the live vpAMM price. Someone who buys vFiat just before the termination moves that price and claims at the better rate, and the vault pays the difference. The pause comes first so that nobody can buy between the decision and the termination. A termination is final.

## Quick reference

| | |
|---|---|
| Order | Pause, co-sign, terminate, release. No other order is safe. |
| Who | Guardian Safe: steps 1, 2 and 4. Curator Safe: step 3. |
| Never | Announce the termination or co-sign before the pause has landed. Release the pause before the termination has landed. |
| Delay | None. Neither the Guardian's calls nor `declareTermination` waits for the Curator delay. |
| What the pause stops | That currency's `expansion`, `contraction`, ssAMM swaps, Guarantor doors, `enforceTermination` and `claimFiat`. Other currencies run on. Holders cannot exit while it lasts, so keep it short. |
| What the pause does not stop | `cosignTermination`, `declareTermination`, `markYield`, and the vault's doors. |

## When an ssAMM theta breach termination is due

An ssAMM theta breach termination has a deadline. When a currency's theta stays below its floor for one whole grace window (`grace_window` in `config.toml`, 7 days at `be0b599d`), anyone can call `enforceTermination`. From then on, one transaction can buy vFiat with a flash loan, terminate the currency and claim. The pause must land before that.

1. Poll each live currency at least daily: read `thetaBreachedAtOf` as [read-core-state](read-core-state.md) says. No event announces a breach.
2. Alert when the value is not zero. Tell the Guardian and the Curator at once, with the currency id and the time the value names.
3. If theta has not recovered, land the pause within 6 days of that time. The time below the floor never exceeds the time since the breach, so this leaves at least one day.

The clock does not count paused time. If the pause ends with no termination, the clock continues, and the public termination can fall due.

## Steps

1. The Guardian pauses the currency with `pause(false, id, duration)` on `MetaVifi`. For an ssAMM theta breach termination, do this by day 6 of the grace window. Choose a duration long enough to finish step 3. The 7-day rows in [Emergency pause](../signers/emergency-pause.md#step-3-queue-the-pause) work, because step 4 ends the pause early.
2. Confirm the pause on-chain: `cast call <MetaVifi> "pausedUntilOf(bytes32)(uint256)" <id>` is in the future. Then tell the community that the currency will be terminated, that trading in it is paused, and that claims open after the termination. Do not announce it earlier: a public plan with no pause invites buys. Then the Guardian co-signs with `cosignTermination(id)` on `MetaVifi`. Never co-sign first. The co-sign is valid for seven days.
3. The Curator terminates the currency with `declareTermination(id)` on `VifiKeeper`. If this step is late, the Guardian extends the pause before it ends: pause again, and the new duration runs from that moment.
4. Confirm the termination: the `Terminated` event for the currency. Then the Guardian releases the pause with `pause(false, id, 0)`. Claims through `claimFiat` open then. Tell the community that they can claim. Never release before step 3 has landed.

**Confirm:** `currency(bytes32)` shows `terminated` as true, and `pausedUntilOf(bytes32)` is not in the future.

## If something goes wrong

| Case | Do |
|---|---|
| The co-sign landed before the pause | Pause at once. Anyone could buy in between. Compare the vpAMM price with the price before the co-sign before the Curator signs step 3. |
| The pause ended before the termination | Pause again, then compare the price in the same way. |
| The decision to terminate is dropped | Release the pause, and do not sign step 3. The co-sign lapses after seven days. Until then the vault refuses `deposit`, `mint` and `fulfillEpoch`. |
| A global pause is on | The steps still work. Claims open when both pauses have ended. |

## What this does not cover

- A trader who bought before the pause with its own capital keeps its position. This is accepted ([section 8 of `AUDIT_READINESS.md`](../../../AUDIT_READINESS.md)).
- A forced termination through `markYield` after a venue loss: see [Respond to a pending loss](respond-to-a-pending-loss.md). A pause does not stop it, and does not stop the pending-loss window.
