# Cancel a scheduled Curator action

**For:** signers on the Guardian Safe.
**You need:** a browser, your hardware wallet, and the details of the scheduled action from the block explorer. You do not need an engineer.
**Checked against:** `main` at `9955d46`, Base Sepolia.

The Curator's actions are delayed: the Curator Safe schedules an action, waits, and then executes it. Between the two, the Guardian can cancel it. This is the Guardian's way to stop a scheduled Curator action. A pause does not replace it: a pause leaves the Curator's parameter calls running, except that the vault's `setEpochTiming` reverts while a global pause stands.

A scheduled oracle `resetAnchor` has a second stop: it reverts when it executes unless the Guardian Safe has approved its currency and range. Do not approve one you do not want. See [Approve an oracle anchor reset](approve-an-oracle-reset.md).

A queued core upgrade is not a Curator action. It is cancelled on the upgrade timelock: see [Upgrade the core](../operators/upgrade-the-core.md).

## Quick reference

| | |
|---|---|
| Who decides | The Guardian signers, by signing. Any one of them can propose a cancel and queue it; it runs once the Guardian Safe's threshold of signers have signed. |
| Contract and function | `VifiGovernance`, `cancel(caller, target, data)` |
| What you can cancel | A call that a Curator Safe has scheduled and not yet executed, to a function the Curator role holds. The Guardian is also the guardian of the Allocator role, so it can cancel a call an Allocator scheduled. The Allocator has no delay at genesis, so it schedules nothing. |
| What you cannot cancel | Anything the Admin, the Owner, the Allocator or the Guardian does: those act at once, with nothing scheduled. A Curator's `declareTermination` and its `deployHubToHeadroom` above the Allocator's cap also act at once. For a termination, the Guardian's control is the co-sign: do not co-sign. An action already executed. |
| Deadline | The action's scheduled time. After that, the Curator Safe can execute it at any moment until the execution window ends. The window is `VifiGovernance.expiration()`: 1 day (86,400 seconds) in `config.toml`, and at most 7 days. After that the action expires. Cancel well before the scheduled time. |
| Other canceller | The Admin Safe can also cancel any scheduled call. The Curator Safe can cancel its own. |
| Base Sepolia | The rehearsal uses the mainnet Curator delay, 1 day, once the Owner Safe has set it on the current genesis, so Curator actions there are scheduled and can be cancelled. A genesis starts with a delay of 0, and nothing is scheduled until the Owner Safe has set it. |

## When to use

Cancel when a scheduled Curator action should not happen:

- it was not announced in the signers' channel, or does not match its announcement,
- its arguments are wrong: a wrong address, an amount out of line, a currency's opening rate that is no longer right,
- it is a currency admission (`createCurrency`) whose `ssammHook` or `varqHook` differs from the addresses in the proposal's output (the proposal recomputes both from the first-party code),
- the Curator Safe or one of its signers may be compromised,
- the conditions it was scheduled for have changed.

Every scheduled action is announced by a proposer when it is scheduled. Treat one that was not announced as a possible compromise of the Curator Safe.

## Step 1: Find the scheduled action

You need three values from the scheduling: the **caller**, the **target** and the **data**.

1. On the block explorer ([Base Sepolia](https://sepolia.basescan.org)), open `VifiGovernance` at the address in the [deployment record](../../../deployments/84532.md) (the current deployment at the top of the record), and go to its **Events** or **Logs** tab.
2. Find the `OperationScheduled` event for the action. It holds:
   - `operationId`: the action's id,
   - `nonce`: how many times this same call has been scheduled,
   - `schedule`: the earliest time it can execute, in seconds since 1970 (UTC),
   - `caller`: the Safe that scheduled it. It must be the Curator Safe,
   - `target`: the contract the action changes,
   - `data`: the call to that contract.
3. Copy `caller`, `target` and `data` in full. A batch of Curator calls schedules each call separately: one event per call, and one cancel per call.
4. Convert `schedule` to a date and post it in the channel. That is your deadline.

To check the action is still pending, open `VifiGovernance` → **Read Contract** → `getSchedule` with the `operationId`. A non-zero value is the time it can execute. Zero means it has executed, been cancelled, or expired.

## Step 2: Queue the cancel

1. Post in the signers' channel: which action you propose to cancel, why, and its deadline.
2. Open the Guardian Safe from your bookmark at <https://app.safe.global>, on the right network.
3. **Apps → Transaction Builder.** Enter the `VifiGovernance` address. If the builder shows the contract's functions, choose `cancel` and fill in `caller`, `target` and `data` exactly as copied. If it does not, ask a proposer for the calldata, and turn on **Custom data** to paste it.
4. Set the value to 0. For several calls, add one `cancel` for each, in one batch.
5. **Create batch → Send batch.** As an owner, sending it signs it. Check the device as in Step 3 first.
6. Post the Safe nonce and the three hashes your device showed.

## Step 3: Check and sign

If the deadline is more than a day away, ask a proposer to confirm the hashes with `make safe-tx-hash` and follow the full [signing process](how-to-sign.md). If it is closer, each signer checks:

- [ ] The Safe is the Guardian Safe, on the right network, opened from your own bookmark.
- [ ] Each call goes to `VifiGovernance`, at the address in the deployment record, with value 0. A batch of several cancels goes through MultiSendCallOnly; a single cancel makes no delegatecall.
- [ ] Each call decodes as `cancel`, and its `caller`, `target` and `data` match an `OperationScheduled` event you have read yourself on the explorer.
- [ ] Your device shows the Guardian Safe's domain hash from the [deployment record](../../../deployments/84532.md#governance), and the same message hash as the signer who queued it.

Then sign. The last signer executes.

## Step 4: Confirm it took effect

1. On the explorer, the transaction shows **Success**, and an `OperationCanceled` event from `VifiGovernance` with the action's `operationId` and `nonce`.
2. `getSchedule` with the `operationId` returns 0.
3. Post the transaction hash in the channel, and tell the Curator's signers that the action was cancelled and why.

If the cancel reverts with `AccessManagerNotScheduled`, the action is no longer pending: it executed, or it was already cancelled. Check which on the explorer. If it executed, follow the runbook for what it changed, and escalate. An action that only expired does not revert the cancel: the cancel clears its record, and `getSchedule` already reads 0 for it.

## After cancelling

A cancel stops this one scheduling. The Curator Safe can schedule the same action again, and the Guardian would have to cancel it again.

- **The action was a mistake:** the proposer corrects it and schedules it again, announced as usual.
- **The Curator Safe may be compromised:** cancelling is not enough. Ask the Owner Safe's signers to [remove the Curator](owner.md#remove-a-curator-or-allocator), which takes effect at once. Until then, watch for new schedulings and cancel each one. Escalate to the security contact.

### Contacts

| Who | How to reach them |
|---|---|
| Guardian signers | TBD |
| Owner signers | TBD |
| Security contact | TBD |
| Signers' channel | TBD |
