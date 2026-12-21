# Emergency pause

> The pause scope is the rule of #378: every user door is paused, and a door only a role can call is not, except that a global pause also stops the vault's `setFees` and `setEpochTiming`.

**For:** signers on the Guardian Safe.
**You need:** a browser, your hardware wallet, and this page. You do not need an engineer: any Guardian signer can propose a pause and queue it, and the pause happens when the Guardian Safe's threshold of signers sign it.
**Checked against:** `main` at `9955d46`, Base Sepolia.

This page is the fast path. Its checks are a shortened form of [How to check and sign a ViFi Safe transaction](how-to-sign.md); read that page first, before you ever need this one.

## Quick reference

| | |
|---|---|
| Who decides | The Guardian signers, by signing. Any one of them can propose a pause and queue it; it runs once the Safe's threshold of signers (M of N, shown on the Safe's home screen) have signed. Engineers raise problems with the Guardian signers; they never propose or sign a pause. |
| Safe | Guardian, `0xf58aC8A8D935dC027C4ea146039B1F6Ac154597F` on Base Sepolia. |
| Contract and function | `MetaVifi`, `pause(isGlobal, ccy, duration)` |
| Delay | None. The pause starts in the block that executes it. |
| Longest pause | `pauseMax()` on `MetaVifi`, per call. The code allows at most 7 days (604,800 seconds), and `config.toml` sets 7 days. A longer call reverts with `Core__PauseDurationExceedsMax`. Read `pauseMax` on the explorer before you use the 7-day calldata. A pause ends by itself. |
| Extend | Pause again before it ends. The new pause runs from that moment; it does not add to the old one. |
| End early | Pause again with a duration of 0. This takes the full signing process, never this fast path. |
| Who can end it | Only the Guardian Safe, with `pause` and a duration of 0. There is no `unpause` function. The Owner, the Curator and the Allocator hold no pause door. |

## When to use

Pause when funds or prices are at risk and every minute counts:

- an exploit is draining funds, or an unexplained transaction is moving them,
- the oracle publishes a rate that is plainly wrong,
- a yield venue or a currency's rwaFiat token is failing, frozen or behaving strangely,
- a role key or a Safe signer may be compromised,
- a security researcher reports a live vulnerability.

A pause stops every door a user can call, including the ssAMM swap and every exit. A global pause also stops the vault's two role setters, `setFees` and `setEpochTiming`. It stops no other door only a role can call, and not the oracle feed, loss marking, the Curator's write-down of a silent venue or token transfers. Read the table in Step 2 before you choose a scope.

If the threat is a Curator action that is scheduled but not yet executed, the Guardian can cancel it instead: see [Cancel a scheduled Curator action](cancel-a-scheduled-action.md).

## Step 1: Raise the alarm

Post in the signers' channel and call the other Guardian signers. You are proposing a pause; it needs the threshold of Guardian signers to agree by signing. The message needs only: what you saw, where (a transaction or address), and which pause you propose. Do not wait for a full diagnosis. A signer who does not agree says so in the channel and does not sign.

## Step 2: Choose the scope

The pause has two settings. Ask one question: **can the problem reach the vault's USDC?**

- **Yes, or you cannot tell → global pause.** A venue failing, the float draining, a compromised role, an exploit you do not yet understand.
- **No, it is one currency's problem → pause that currency.** Its oracle, its swaps, or its ssAMM pool. A currency pause stops that currency's user doors only, and leaves the vault and every other currency running.

Each column is one choice. Read down it to see what that choice stops. A global pause stops everything a currency pause stops, in every currency, and the vault as well.

| What happens to… | If you pause **globally** | If you pause **one currency** (say NGN) |
|---|---|---|
| Swaps between USDC and that currency's vFiat (`expansion`, `contraction`) | stopped | stopped |
| The ssAMM swap between that currency's vFiat and its rwaFiat | stopped | stopped |
| Guarantor doors of that currency (`addLiquidity`, `requestRemoveLiquidity`, `removeLiquidity`, `claimBook`, `claimEscrow`, `sweepssAMM`) | stopped | stopped |
| Rent claims (`claimRent`), termination enforcement (`enforceTermination`) and holder claims after a termination (`claimFiat`) for that currency | stopped | stopped |
| The same doors in every other currency (COP, TTD, ARS) | stopped | runs |
| vifiUSDC deposits, `mint`, `requestRedeem`, `rollOpenEpoch`, `fulfillEpoch`, `fund`, `clearDust`, `setOperator`, redeem and withdraw, and the role setters `setFees` (Owner) and `setEpochTiming` (Curator) | **stopped** | runs |
| Allocator and role moves (`pushToHub`, `pullFromHub`, `deployHubToHeadroom`, `deployIdle`, `collectManagerFee`, the vault's `putFloat` and `drawFloat`, admitting a currency) | **runs** | runs |
| The Allocator's depth moves (`addDepth`, `removeDepth`) | **runs, until a queued vault redemption epoch is eligible; then they revert (`Core__DepthDuringEligibleEpoch`) until the pause has ended and someone has called `fulfillEpoch` on the vault to strike it** | runs |
| Yield and loss marking (`markYield`, `realizeForLoss`), `convertExcessHeadroom`, the Guardian's co-sign and the Curator's `declareTermination` | **runs** | runs |
| The Curator's doors for a silent yield venue (`writeDown`, `forceDelistAdapter`, `recoverRetiredVenue`) | **runs** | runs |
| Oracle publishing (`publishRate`, `poke`), and the parameters of the Curator and the Allocator (`setOtcPrices`, `setOtcFloors`, `setThetaMin`, `setAlphaBps`, venue listing, capping and delisting) | **runs** | runs |
| Token transfers | **runs** | runs |

A pause neither stops nor tolls the pending-loss window, unlike the theta clock. While a loss stays pending, the window (`pendingLossWindow()`, 7 days from `pendingLossSince()`) runs on through a pause, and past it the next `markYield` or `realizeForLoss` closes currencies in registry order until the loss is booked, as the table row for marking says.

A pause freezes user exits: a global pause stops vifiUSDC holders from claiming their USDC, and any pause stops the ssAMM exit, the Guarantor doors and `claimFiat` for its scope. Use it when that is safer than letting the money leave. Only a global pause can stop the vault: it has no per-currency setting. A pause lasts at most `pauseMax()`, and the Guardian can pause again when it ends.

While a pause runs, the time does not count toward a theta breach, and `enforceTermination` refuses for the paused scope.

A pause does not stop a scheduled Curator action from executing, except that a scheduled `setEpochTiming` reverts while a global pause stands. A scheduled call stays executable for one day (`admission_execution`, 86,400 seconds in `config.toml`) and a pause can last 7 days, so a `setEpochTiming` that expires inside a pause must be scheduled again after the pause, and the Curator delay waited again. This applies once the Curator has a delay: on Base Sepolia it is 0 and nothing is scheduled. It does not stop a currency admission. If the threat is a scheduled Curator action, [cancel it](cancel-a-scheduled-action.md).

### A silent yield venue whose freeze window ends too soon

When a yield venue stops answering, the vault's price doors (`deposit`, `mint`, `fulfillEpoch`) stay shut until the venue's freeze window ends, at `endsAt`. The Curator writes the venue down in that time, as the [write-down runbook](../operators/write-down-a-silent-venue.md) says. If the write-down cannot execute before `endsAt`, the doors open and the vault prices the venue at its old watermark. This happens when a schedule was posted late, or when a venue goes silent a second time on a stamp older than its window: that second silence has no freeze at all. The signal is four conditions that all hold. `aycStatus()` lists the venue as unreadable. `silentSince(venue)` is not 0, and either `silentSince(venue) + freezeWindow` (the window from `admissionParams(venue)`) is already in the past, or it is close and no write-down is scheduled to be valid before it. No write-down has landed for this silence: the venue has no `AdapterWrittenDown` log with a block time at or after `silentSince(venue)`, and `aycMarked(venue)` is above 0. Do not pause when `silentSince(venue)` is 0: the doors are shut then, and a `markYield` stamps the silence. Do not pause for a venue already written down for this silence: after `endsAt` the vault prices it at the Curator's value. Then:

1. Pause globally before `endsAt`, or at once for a stale stamp. Use the global row of Step 3 with a duration longer than the Curator delay (read it from the live Curator role, as Step 3 of the write-down runbook says) and the time the write-down needs, and at most `pauseMax()`. The pause closes `deposit`, `mint` and `fulfillEpoch`. It does not stop `writeDown`, `forceDelistAdapter` or `recoverRetiredVenue`.
2. The Curator executes the write-down.
3. Once the write-down has landed, release the pause with a duration of 0 (Step 6, **To end early**). Until then the pause also stops every other user door, so end it as soon as the write-down has landed.

## Step 3: Queue the pause

Every pause is one call to `MetaVifi` with no ETH. Copy the calldata from this table: it does not depend on the network.

| Pause | Calldata |
|---|---|
| Global, 7 days | `0xf3facf42000000000000000000000000000000000000000000000000000000000000000100000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000093a80` |
| NGN only, 7 days | `0xf3facf420000000000000000000000000000000000000000000000000000000000000000c86df68658952a08317197d7ef595a27d44b37f41622030c813206b26f6753490000000000000000000000000000000000000000000000000000000000093a80` |
| COP only, 7 days | `0xf3facf420000000000000000000000000000000000000000000000000000000000000000a3f2fb10f2d2732db45371522bc30665878efaf15488af45e999716674c1a5330000000000000000000000000000000000000000000000000000000000093a80` |
| TTD only, 7 days | `0xf3facf420000000000000000000000000000000000000000000000000000000000000000f11541c94235fd9003ed727951efb7051aec66b906c8a76a4ede55d9b1d92e850000000000000000000000000000000000000000000000000000000000093a80` |
| ARS only, 7 days | `0xf3facf4200000000000000000000000000000000000000000000000000000000000000008fd50654b7dd2dc839f7cab32800ba0c6f7f66e1ccf89b21c09405469c2175ec0000000000000000000000000000000000000000000000000000000000093a80` |

Every row starts with `0xf3facf42` (the `pause` function) and ends with `093a80` (604,800 seconds). A currency row works only for a currency that is admitted: `pause` reverts for an unknown currency id. A global row must carry an all-zero `ccy`.

1. Open the Guardian Safe from your bookmark at <https://app.safe.global>, on the right network.
2. **Apps → Transaction Builder.** Enter the `MetaVifi` address from the [deployment record](../../../deployments/84532.md) (Base Sepolia: `0x2492B9EAeD6297b53B063924f3f79F2632304818`).
3. Turn on **Custom data**. Set the value to 0 and paste the calldata for your pause.
4. **Add transaction → Create batch → Send batch.** As an owner, sending it signs it. Check the device as in Step 4 first.
5. Post in the channel: which pause, the Safe nonce, and the three hashes your device showed.

## Step 4: Check and sign (fast path)

Each signer, including the one who queued it:

- [ ] The Safe is the Guardian Safe, on the right network, opened from your own bookmark.
- [ ] The transaction is a single call: no Multisend, no delegatecall, value 0.
- [ ] The call goes to `MetaVifi`, at the address in the deployment record.
- [ ] Safe{Wallet} decodes it as `pause` with the arguments you agreed: `isGlobal` true and `ccy` all zeros, or `isGlobal` false and `ccy` the currency's id from the table above; `duration` 604800.
- [ ] Your device shows the domain hash `0xa055a184557d34d771275c7c6792c07914ad18a8912483bcf998f6a566287625` (Guardian Safe, Base Sepolia). A different domain hash means the wrong Safe or the wrong network.
- [ ] Your device shows the same message hash as the signer who queued it. Compare it by voice or in the channel.

If a proposer or a technical signer can run `make safe-tx-hash` at once, have them confirm the message hash too. Do not wait for it.

Then sign. The last signer executes.

**What this fast path does not catch.** Comparing message hashes between signers proves that everyone signs the same transaction. It does not prove that the transaction is the one in the table, if the Safe{Wallet} site itself is compromised and shows every signer the same wrong one. The checks of the decoded call above are what cover that. One pause call stops the protocol for at most `pauseMax()` (7 days or less), and the signers can end it at any time. That is why this path trades the independent hash check for speed. Ending a pause early, and every other Guardian action, takes the full process.

## Step 5: Confirm it took effect

1. Open the executed transaction on the block explorer ([Base Sepolia](https://sepolia.basescan.org)). It must show **Success**, and a `PauseSet` event from `MetaVifi`.
2. Read the `until` value in that event. It is the time the pause ends, in seconds since 1970 (UTC). Convert it to a date, and post it in the channel.
3. On the explorer, open `MetaVifi` → **Read Contract**. `pausedUntil` (global) or `pausedUntilOf` with the currency id must equal `until`.
4. Set a reminder a day before `until`, to decide whether to extend the pause.

## Step 6: After the pause

- **Within the first hour:** write down what happened and when, with transaction hashes. Tell the team and the security contact. Decide who will speak publicly, and what they will say.
- **Within a day:** find the cause, and plan the fix and how the protocol will resume.
- **To extend:** queue the same pause again before `until`. Use the full signing process unless the threat is still active.
- **To end early:** a proposer posts a request for a pause with duration 0, and the signers follow the full [signing process](how-to-sign.md). The calldata for ending a global pause is `0xf3facf42000000000000000000000000000000000000000000000000000000000000000100000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000`. To end one currency's pause, take its row from the table in Step 3 and replace `093a80` with `000000`. The pause then ends in the block that executes the transaction.
- **To let it run out:** do nothing. Everything resumes at `until`. Check that the cause is fixed before then.
- **After it ends:** if a queued vault redemption epoch became eligible during a global pause, the Allocator's `addDepth` and `removeDepth` stay shut until someone calls `fulfillEpoch` on `VifiUSDC` for it. Anyone can call it, once for each such epoch.

## Closing at a chosen rate (terminateAt)

Before signing, read `ViFiLens.terminationBand(id)`. If `lossPending` is true, run `markYield` or `realizeForLoss` and read again. If `venueSilent` is true, wait for the venue or write its mark down; a stale sUSDS rate also counts as a silent venue. When both are false, any rate in the band is accepted; the default is the top. If a loss stays pending, `terminateAt` cannot close the currency. The forced close at spot follows when the loss window ends.

To close a currency at a chosen rate: (1) the Guardian pauses the currency or the protocol; (2) the Guardian co-signs with `cosignTermination(id)`; (3) the Curator reads `ViFiLens.terminationBand(id)` as above, picks `lockedD` in WAD inside the band, and calls `VifiKeeper.terminateAt(id, lockedD)` within seven days of the co-sign. The call has no execution delay. The pause stays on, so claims wait for its release; the rate does not change. A rate outside the band, a missing or lapsed co-sign, no pause, a standing loss or a silent venue reverts.

## If Safe{Wallet} is down, or you cannot reach enough signers

- **Safe{Wallet} is down:** use the backup interface that the team has agreed (TBD). The calldata above works in any interface.
- **Not enough signers:** keep calling the others. The pause cannot run without the Safe's full threshold. Tell the security contact, and write down why it took longer.

### Contacts

| Who | How to reach them |
|---|---|
| Guardian signers | TBD |
| Security contact | TBD |
| Signers' channel | TBD |
