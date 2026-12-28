# Upgrade the core, cancel an upgrade, or lock upgrades

For proposers, the Owner Safe and the Guardian Safe. No deployment of this core exists yet, and this procedure has not been rehearsed on a live network. **There is no upgrade script yet.** Deploying the new logic contract and building the Safe batches are manual until one exists.

## Who can do what

| Step | Who | Where |
|---|---|---|
| Queue an upgrade | Owner Safe | `schedule` on the upgrade timelock |
| Cancel a queued upgrade | Owner Safe or Guardian Safe | `cancel(id)` on the timelock |
| Execute it after the delay | Guardian Safe | `execute` on the timelock |
| Lock upgrades for good | Queued and executed the same way, with `lockUpgrades()` as the call | |

The delay is `[upgrade.<chainId>].delay` in `config.toml`: 7 days on Base mainnet. The timelock is the `TimelockController` entry in the deployment record. `<Core>` is the proxy, the `ERC1967Proxy` entry.

## What an upgrade can change

- It can replace all of the core's code, and every limit fixed in that code.
- It can replace the upgrader, and it can remove the lock. Until upgrades are locked, the delay is the only protection.
- It keeps the storage. A new logic contract must only add variables after the last one. It must never reorder, remove or resize one.
- Nothing is frozen while an upgrade waits. Holders can use every door during the delay. A pause stops exits, so it does not help them leave.

## Before you queue

1. Build the new logic contract from a release tag, with the constructor arguments you intend. Its last argument is the upgrader: pass the same timelock unless the upgrade is meant to move it.
2. Compare the storage layout with the live release: `forge inspect MetaVifi storageLayout` at both tags.
3. Deploy the logic contract. It cannot be initialized on its own.

## Queue, watch, execute

1. Owner Safe: `schedule(<Core>, 0, <upgradeToAndCall(<logic>, 0x)>, 0x0, <salt>, <delay>)` on the timelock.
2. Publish the operation id and the logic address. Watch the timelock's `CallScheduled` event. Treat one that nobody announced as an incident, and cancel it.
3. Anyone: check that the code at `<logic>` is the build of the tag.
4. After the delay, Guardian Safe: `execute(<Core>, 0, <the same calldata>, 0x0, <salt>)`.
5. Confirm: the proxy's implementation slot holds `<logic>`, and `upgrader()` and `upgradesLocked()` read as intended.

The call reverts with `Core__UpgradeDuringLock` if it runs inside a v4 lock. Send it as its own transaction.

`make verify-genesis` compares the core with the genesis record, so it fails after an upgrade until the tool reads the upgrade's record.
