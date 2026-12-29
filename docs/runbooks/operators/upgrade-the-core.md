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
- A queued upgrade never expires. The timelock keeps it runnable until someone cancels it, so an old one can roll the core back to older code.
- One delayed `updateDelay(0)` on the timelock makes every later upgrade instant. Treat a queued call to the timelock itself like a queued upgrade.
- It keeps the storage. A new logic contract must only add variables after the last one. It must never reorder, remove or resize one.
- Nothing is frozen while an upgrade waits. Holders can use every door during the delay. A pause stops exits, so it does not help them leave.

## Before you queue

For a fix whose code would show a live bug, follow [Security fix](#security-fix-keep-the-code-private-until-it-runs) instead.

1. Build the new logic contract from a release tag, with the constructor arguments you intend. Its last argument is the upgrader: pass the same timelock unless the upgrade is meant to move it.
2. Compare the storage layout with the live release: `forge inspect MetaVifi storageLayout` at both tags. That list leaves out two structs that also live in the proxy. Compare `AycStorage` in `src/lib/AycLib.sol` and `OtcStorage` in `src/lib/OtcLib.sol` by hand, with their location constants.
3. Deploy the logic contract. It cannot be initialized on its own.

## Queue, watch, execute

Before you queue, and after every execute, cancel every pending operation that you no longer mean to run.

1. Owner Safe: `schedule(<Core>, 0, <upgradeToAndCall(<logic>, 0x)>, 0x0, <salt>, <delay>)` on the timelock.
2. Publish the operation id and the logic address. Watch the timelock's `CallScheduled` event. Treat one that nobody announced as an incident, and cancel it.
3. Anyone: check that the code at `<logic>` is the build of the tag.
4. After the delay, Guardian Safe: `execute(<Core>, 0, <the same calldata>, 0x0, <salt>)`.
5. Confirm: the proxy's implementation slot holds `<logic>`. Then read `upgrader()`, `governance()`, `usdc()`, `poolManager()` and `upgradesLocked()` on the proxy. An upgrade can change each of them.

The call reverts with `Core__UpgradeDuringLock` if it runs inside a v4 lock. Send it as its own transaction. The calldata of an upgrade cannot call a `nonReentrant` function of the new logic: it reverts with `ReentrancyGuardReentrantCall`.

The deployment checks compare the core with the genesis record. After an upgrade, every `make` recipe with a `check-*` prerequisite refuses, the propose recipes included, until the tool reads the upgrade's record.

## Security fix: keep the code private until it runs

Use this when the new code would show a live bug. This repo is public, so a commit, pull request, tag or release here shows the fix.

1. Write, review and test the fix in a private repository. Compare the storage layout.
2. Compute the `CREATE2` address of each changed library. Link the new logic against them.
3. Compute the `CREATE2` address of the new logic with a random salt.
4. Rehearse the execute batch on a fork. Do not add it to the Safe transaction service, which is public.
5. If the bug can drain funds, the Guardian Safe pauses first.
6. Owner Safe: queue `upgradeToAndCall(<logic>, 0x)`. The address has no code yet.
7. Publish the operation id, the logic address, the deployer, the salt and the initcode hash. They fix the code now without showing it.
8. Renew a pause before it ends. One pause lasts at most 7 days.
9. After the delay, Guardian Safe: send one batch that deploys the libraries and the logic, then executes. Collect signatures outside the Safe transaction service. If someone already deployed a contract at its address, remove that step.
10. Confirm the implementation slot, then release the pause.
11. Publish the source, the tag and the deployment record.

## Change a Safe on the timelock

Timelock roles are separate from `VifiGovernance`. Replacing a Safe there leaves the old Safe on the timelock.

1. Owner Safe: queue one `scheduleBatch` on the timelock that calls `grantRole` for the new Safe and `revokeRole` for the old one, for each role it holds.
2. Current Guardian Safe: execute it after the delay. Do this before the old Safe is retired.

Only the current executor can run a change of executor, and it can also cancel it. If the Guardian Safe is lost or hostile, no upgrade and no lock can ever run. If the Owner Safe is lost, nothing can be queued.
