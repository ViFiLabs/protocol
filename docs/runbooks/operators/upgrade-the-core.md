# Upgrade the core or cancel an upgrade

For proposers, the Owner Safe and the Guardian Safe. No deployment of this core exists yet, and this procedure has not been rehearsed on a live network. **There is no upgrade script yet.** Deploying the new logic contract and building the Safe batches are manual until one exists.

## Who can do what

| Step | Who | Where |
|---|---|---|
| Queue an upgrade | Owner Safe | `schedule` on the upgrade timelock |
| Cancel a queued upgrade | Owner Safe or Guardian Safe | `cancel(id)` on the timelock |
| Execute it after the delay | Guardian Safe | `execute` on the timelock |

The delay is `[upgrade.<chainId>].delay` in `config.toml`: 7 days on Base mainnet. The timelock is the `TimelockController` entry in the deployment record. `<Core>` is the core's proxy: the `ERC1967Proxy` entry whose first constructor argument is the `MetaVifi` logic contract.

## What an upgrade can change

- It can replace all of the core's code, and every limit fixed in that code.
- It can remove the check that keeps the upgrader.
- The core has no function that ends upgrades. The two Safes and the delay are the protection for as long as upgrades can run.
- The core refuses new logic that names another upgrader. A planned move takes two upgrade calls: [Move the upgrader](#move-the-upgrader).
- A queued upgrade never expires. The timelock keeps it runnable until someone cancels it, so an old one can roll the core back to older code.
- One delayed `updateDelay(0)` on the timelock makes every later upgrade instant. Treat a queued call to the timelock itself like a queued upgrade.
- It keeps the storage. A new logic contract must only add variables after the last one. It must never reorder, remove or resize one.
- It cannot reach `VifiGovernance`, `ViFiFactory`, `VifiKeeper` or a `HookBeacon`. See [Release rule](#release-rule).
- Nothing is frozen while an upgrade waits. Holders can use every door during the delay. A pause stops exits, so it does not help them leave.

## Contracts that depend on the core

These contracts hold the core's address and call it with fixed selectors. An upgrade does not change their code. New logic must keep each function they call: its arguments, its return layout and its units. `test/CoreAbi.t.sol` holds the selectors and the return lengths.

| Contract | What it calls on the core | Can it be replaced? |
|---|---|---|
| `VARQHook` | `factory`, `expansion`, `contraction`. The core also calls its `varqCallback` | Its code, through the VARQ beacon ([Upgrade a hook](#upgrade-a-hook)). Not its address |
| `ssAMMHook` | `factory`, `keeper`, `rentIndex`, `pausedUntil`, `pausedUntilOf`, `syncTheta` | Its code, through the ssAMM beacon. Not its address |
| `vpAMMHook` | `factory`. It accepts swaps and liquidity from the core alone | Its code, through the vpAMM beacon. Not its address |
| `HookBeacon` (three) | `upgrader`, at each upgrade of a hook | No. New core logic that drops `upgrader()` stops upgrades of all three |
| `OracleGate`, `OracleZk` | `upgrader`, at each upgrade of the oracle. The gate reads `governance` once, when its logic is built | Their code, through their proxies ([Upgrade the oracle](#upgrade-the-oracle)). Not their addresses. New core logic that drops `upgrader()` stops upgrades of both |
| `ViFiFactory` | `keeper`, `registerCurrency`, `currency`, `usdc`, `poolManager` | Only with migration code: `setFactory` runs once |
| `VifiKeeper` | `currency`, `usdc`, the Guarantor, depth, loss and termination doors, `navL`, the pause reads | Only with migration code: `setKeeper` runs once |
| `VifiUSDC` | the float doors and the reads that price a share, and `upgrader` at each upgrade of the vault | Its code, through its proxy ([Upgrade the vault](#upgrade-the-vault)). Not its address: `setVault` runs once, and the proxy holds the depositors' shares. New core logic that drops `upgrader()` stops upgrades of it |
| AYC adapters | `gainCeilingBps`. Only the core moves their position | Yes. Delist the venue and list a new adapter |
| `ViFiLens` | raw slots through `extsload`, and a copy of the core's maths | Yes. Deploy a new one |

Adding a field to `DataTypes.Currency` or to `AdmissionParams` keeps the storage but changes selectors and return layouts. The bound contracts then call a function that no longer exists.

Two rules:

1. **Replace the factory and the keeper in one call.** The keeper holds the factory as an immutable, and the factory admits only the keeper that the core names. The migration code in the new logic sets both pointers in the same `upgradeToAndCall`. `VifiGovernance.bindKeeper` also runs once, so the Admin Safe maps the new keeper's gated functions with `setTargetFunctionRole`.
2. **Deploy a new lens after each upgrade.** The old lens still answers, with the maths of the old logic. Run `make deploy-lens` from the new release tag. The lens takes no role.

## Release rule

The deployment check compares every deployed contract with the build of one checkout. So a release must not change the bytecode of `ViFiFactory` or `VifiKeeper` unless it replaces them. The same holds for `VifiGovernance`, `HookBeacon`, `TimelockController` and `ERC1967Proxy`, which nothing can upgrade. A dependency bump can change the last two. A release that breaks this rule fails the check before the queue, and every `make` recipe with a `check-*` prerequisite refuses at its tag.

The check reads the factory, the keeper and the governance from the genesis record. A release that replaces one of them must also change the check.

## Before you queue

For a fix whose code would show a live bug, follow [Security fix](#security-fix-keep-the-code-private-until-it-runs) instead.

1. Build from a release tag (`make compile`). Choose the constructor arguments. The last one is the upgrader: pass the timelock that the proxy already has. The core refuses another one.
2. Check the storage layout against the live release, from the new tag. It fails on a moved, retyped, resized or removed variable or struct member, and on a moved `AycStorage` or `OtcStorage` location. It does not see the fields of a word that the code packs by hand (`_pack` in `src/lib/OtcLib.sol`). Compare those by hand:
   `git show <live tag>:tooling/storage_layout.json > /tmp/live_layout.json`
   `python3 tooling/check_storage_layout.py --against /tmp/live_layout.json`
   A live release with no `tooling/storage_layout.json` needs the file first: record it from that tag.
3. Deploy the changed libraries and the logic contract: [Deploy and prove the code](#deploy-and-prove-the-code).
4. Say what old records read under the new logic: [New state](#new-state) and [Running clocks](#running-clocks).
5. Map every new or changed gated function: [Gated functions](#gated-functions).
6. Check the deployed logic contract: [Check before you queue](#check-before-you-queue).

## New state

A new variable reads zero for every currency, venue and clock from before the upgrade.

1. For each new variable, write down what an old currency, an old venue and a running clock read. Say why zero is correct, if it is.
2. If zero is wrong, fill the value in a `reinitializer(n)` function of the new logic. Send that call as the data of the SAME `upgradeToAndCall`. A later transaction leaves every block in between with zero.
3. Gate the function on the upgrader. Without the gate, anyone can run it first. In the second upgrade of [a move](#move-the-upgrader), gate the function on the old upgrader.
4. The function must not be `nonReentrant`, and it must not call back into the core: `upgradeToAndCall` holds the reentrancy guard.
5. A loop over `currencyIds` also visits terminated currencies. The core limits live currencies only, so measure the gas of the call. Skip a terminated currency unless its claims read the value. If the call does not fit in one transaction, do not split it. Make the new logic read zero as "not set", and fill the values later.
6. After the execute, the deployment check prints a higher initialized version of an upgraded proxy as a `note:` line.

`test/CoreUpgradeState.t.sol` runs this shape.

## Running clocks

The core stores when a clock started and reads its length from the logic. Before you queue, and again before you execute, read each running clock and work out its state under the new limits. Do not shorten a window while its clock runs: a close cannot be undone.

| Record | Read against | What a changed limit does |
|---|---|---|
| Theta breach | `graceWindow` | Shorter: a running breach can be over at once, and anyone can close the currency |
| Pending loss | `pendingLossWindow` | Shorter: the next raise closes currencies |
| Guardian co-sign | `COSIGN_LAPSE` | Longer: a lapsed co-sign is live again, because the record is never cleared |
| Defend budget | `defendWindow` | Shorter: the budget resets early |
| Theta floor | the floor range | A floor outside the new range stays. Only a new write is checked |

`pausedUntil`, `depthNextAt` and each venue's `freezeWindow` are stored values. A changed limit does not move them. [Read core state](read-core-state.md) says how to read the records.

## Gated functions

`VifiGovernance` writes its role table once, and an upgrade does not change it. A gated function that the new logic adds, or whose arguments it changes, has a selector with no row. `AccessManager` gives such a selector to the Admin, with no delay and no Guardian veto. The old role holder is refused.

1. List each gated function that the new logic adds or whose arguments it changes, with its selector and its role. `bindMetaVifi` in `src/VifiGovernance.sol` lists the ones that genesis mapped.
2. Before the execute, the Admin Safe sends `setTargetFunctionRole(<Core>, [<selector>], <role>)` for each one. The upgrade timelock cannot send it: it holds no role in `VifiGovernance`.
3. After the execute, run `make verify-genesis` from the new tag. It prints a `role table` error for each selector of the core, the keeper or the vault whose live role differs from the compiled one.

**Limit.** A new row in a binder, and a new argument list of a gated function, both change the bytecode of `VifiGovernance`, which holds each selector. The check compares that bytecode with the build, so it does not pass from such a tag, before or after the execute ([Release rule](#release-rule)). So keep the name and the arguments of each gated function, and give a new gated function a new name. Do not add its row to `VifiGovernance.sol`: the first release that needs one adds a short list of later rows to `tooling/verify_deployment.py`. That list does not exist yet, so the check does not look for the row of a new function.

## Deploy and prove the code

The core reaches eight libraries by `DELEGATECALL`. A library runs with the core's storage and USDC, and its address is fixed in the logic code.

1. Deploy each library whose code changed, and each library that links a changed one. Use this order: `AycLib`, `OtcLib`, `GuarantorLib`, `WaterfallLib`, `AirlockLib`, `VARQLib`, `TerminationLib`, `MintLib`. Keep the live address of a library that did not change.
2. Deploy the logic contract, linked to those addresses with one `--libraries <path>:<name>:<address>` flag each. Its arguments, in order: `usdc`, `poolManager`, `rrMax`, `governance`, `pauseMax`, `defendWindow`, `defendCapBps`, the termination bounds `(thetaMinFloor, thetaMinCeiling, graceWindow, graceWindowFloor, graceWindowCeiling, pendingLossWindow)`, `upgrader`. It cannot be initialized on its own.
3. Sign with a keystore account (`--account`) or a hardware wallet. Never pass a private key.
4. Record the eight library addresses and the logic address.
5. Compare the code with the tag (the check in the next section).
6. Rehearse the exact Safe batch on a fork of the live chain at the latest block. Then read the core's state on the fork.

## Check before you queue

The timelock accepts any call. The core refuses new logic with another `upgrader()`, but only at the execute, after the delay.

1. Run `make verify-genesis` from the tag of the live release. The check below does not read the live logic of a contract that `UPGRADE` names.
2. In the checkout of the new release tag, run `git fetch --tags`, then `make compile`. The storage layout check compares with each release tag that the checkout has.
3. Run the check from that checkout before you queue, and again before you execute:

```
make check-upgrade CHAIN_ID=<chainId> CORE=<Core> UPGRADE=<Name>:<logic>[:<data>],...
```

`<Name>` is `MetaVifi`, `ssAMMHook`, `VARQHook`, `vpAMMHook`, `OracleGate`, `OracleZk` or `VifiUSDC`. List the upgrades in the order that they must run. Name every upgradeable contract whose code the release changes: the check fails for one that you leave out. `<data>` is the call that fills [new state](#new-state), for a proxy only. On Base mainnet set `CHECK_RPC_URL_8453` and `BUILD_DIGEST`, as for `verify-genesis`.

The check puts each planned logic contract in place of the live one. Then it runs the whole deployment check over that state, with the events replayed. It reads the live logic and the eight libraries from the chain, so you pass no other address. It runs the constructor of each upgradeable contract in an `eth_call` with a state override, so each RPC must support that. It fails when:

- a planned logic contract, or the live one behind another proxy or beacon, is not what the constructor of this checkout's build returns. The arguments are the addresses of the genesis record and the numbers of `config.toml`, and every immutable must match;
- another contract of the deployment is not the build of this checkout;
- the `<data>` of a call is another upgrade call;
- the RPC gives no role grant of the timelock or of the governance, no event of `OracleZk`, or no `CallScheduled` of the planned operation while it waits. The check does not prove that the rest of the answer is complete;
- a planned logic contract already runs;
- another operation waits on the timelock with a call to a contract of this upgrade, or to the timelock. Cancel it first;
- a storage layout does not only append to that of the genesis release and of each later release tag in this history;
- the operation is ready and the live role table lacks a row that this checkout compiles. Before that, the missing row is a `note:` line. See the limit under [Gated functions](#gated-functions).

It prints the id and the salt of one `scheduleBatch` that runs the upgrades in this order, with predecessor `0x0` and value 0. Queue exactly that batch.

Read the `note:` lines. They show the checkout that ran (`git describe --dirty`), each call with its data decoded, and every other operation that waits on the timelock.

The check does not prove these:

- That the execute succeeds, or that `<data>` does what you mean. Rehearse the exact Safe batch on a fork.
- The storage layout against logic that was built from a commit outside this history, such as a release candidate.

## Queue, watch, execute

Before you queue, after every execute, and after an execute that the core refused, cancel every pending operation that you no longer mean to run.

1. Owner Safe: `scheduleBatch([<target>,...], [0,...], [<call>,...], 0x0, <salt>, <delay>)` on the timelock, with the salt that the check printed. The call is `upgradeToAndCall(<logic>, <data>)` on a proxy, and `upgradeTo(<logic>)` on a hook beacon. `<data>` is `0x`, or the call that fills [new state](#new-state). Use `scheduleBatch` also for one call: the check expects its id.
2. Publish the operation id and the logic address. Watch the timelock's `CallScheduled` event. Treat one that nobody announced as an incident, and cancel it.
3. Anyone: run the [check](#check-before-you-queue) on `<logic>` from the tag.
4. Before the execute, do [Before you execute](#before-you-execute).
5. After the delay, Guardian Safe: `executeBatch` with the same targets, values, calls, `0x0` and salt.
6. Confirm: the proxy's implementation slot holds `<logic>`. Then read `upgrader()`, `governance()`, `usdc()` and `poolManager()` on the proxy. Confirm each one, also the ones that the core guards.

The call reverts with `Core__UpgradeDuringLock` if it runs inside a v4 lock. Send it as its own transaction. The calldata of an upgrade cannot call a `nonReentrant` function of the new logic: it reverts with `ReentrancyGuardReentrantCall`.

After the execute, run `make verify-genesis` from the new tag. It reads the live logic from each proxy and beacon, and prints a `note:` line for logic that genesis did not create. From then on, run every `make` recipe from that tag. On a fork rehearsal, do not send a transaction from a Safe's own address: the check fails on it, because it has no Safe execution. Impersonate the owners and use `approveHash` and `execTransaction`.

## Before you execute

1. Run the [check](#check-before-you-queue) again. It must pass, so the Admin Safe has sent every mapping.
2. Read the [running clocks](#running-clocks) again.
3. List the scheduled Curator operations on the core, on `OracleGate` for an oracle upgrade, and on `VifiUSDC` for a vault upgrade (`OperationScheduled` on `VifiGovernance`). `AccessManager` hashes the caller, the target and the data, not a code version. So an operation that was reviewed against the old code runs on the new code, until `[governance.windows].admission_execution` after its delay. Cancel it, or check it again. For the oracle, this covers a scheduled `registerCurrency`, `bindProofRequest` or `resetAnchor`. A standing `resetApproval` also stays.
4. Say if the upgrade moves `nav()`, theta or a fee. The executor is the Guardian Safe. Any account that holds a fully signed Safe transaction can send it, and so picks the block and can trade around the upgrade in the same transaction. If the upgrade moves a price or a share value, pause first and send the transaction privately.
5. Renew the pause. One pause does not cover the wait: the longest pause and the mainnet delay are both 7 days, and a pause is over at its deadline.

## Security fix: keep the code private until it runs

Use this when the new code would show a live bug. This repo is public, so a commit, pull request, tag or release here shows the fix.

1. Write, review and test the fix in a private repository. Compare the storage layout.
2. Compute the `CREATE2` address of each changed library. Link the new logic against them.
3. Compute the `CREATE2` address of the new logic with a random salt. `CREATE2` fixes the code at that address. Do not queue a plain `CREATE` address before its code is deployed: it fixes only the deployer and its nonce, so the code could be chosen after the queue.
4. Rehearse the execute batch on a fork, and run the [check](#check-before-you-queue) there, after the logic is deployed on the fork and before the rehearsal executes. Measure the gas of each transaction against 2^24. On a fork of Base mainnet, name the same node twice: `RPC_URL_8453=http://127.0.0.1:8545 CHECK_RPC_URL_8453=http://localhost:8545`. A private fix has no merge gate log, so take `BUILD_DIGEST` from a second person's clean build of the same commit. Do not add the batch to the Safe transaction service, which is public.
5. If the bug can drain funds, the Guardian Safe pauses first.
6. Owner Safe: queue the `scheduleBatch` of [Queue, watch, execute](#queue-watch-execute), with `<data>` as in [New state](#new-state). The queue makes `<data>` public. The address has no code yet.
7. Publish the operation id, the logic address, the deployer, the salt and the initcode hash. They fix the code now without showing it.
8. Renew a pause before it ends. One pause lasts at most 7 days.
9. Just before the execute, do steps 2 to 5 of [Before you execute](#before-you-execute), and map every new or changed [gated function](#gated-functions). The mapping call is public.
10. After the delay, deploy the changed libraries first, in as many transactions as the 2^24 gas cap of one transaction needs. Then the Guardian Safe sends one Safe batch that deploys the logic and calls `executeBatch`. Keep the pause in force from the first library to the execute. Deployed code is public, so send these transactions back to back. Collect signatures outside the Safe transaction service. If someone already deployed a contract at its address, remove that step. An execute before the logic exists reverts with `FailedCall()`.
11. Confirm the implementation slot, then release the pause.
12. Publish the source, the tag and the deployment record.

## Move the upgrader

The running logic holds the compare of the two upgraders, so a move to a new timelock takes two upgrade calls. One `scheduleBatch` can hold both, so holders then get one delay of notice. The hook beacons, the oracle proxies and the vault proxy read `upgrader()` from the core, so the move carries them. Put any upgrade of theirs before the move in the batch.

1. Deploy the new timelock the way `Deploy.upgradeTimelock` does. From its events, confirm the proposer and the executor, that both can cancel, that the timelock is its only admin and that nothing is queued on it.
2. Cancel every pending operation on the current timelock. A queued upgrade never expires.
3. Write the first logic: the whole core, with the same upgrader. In `_authorizeUpgrade`, take out only the compare that reverts with `Core__UpgraderChanged`. Keep `_onlyUpgrader()` and the v4 lock check.
4. Build the second logic with the new upgrader and that compare back.
5. Deploy both. `make check-upgrade` does not fit a move: it expects the timelock of the genesis record. Run `tooling/check_upgrade_logic.py` on each logic contract from the checkout that built it, the first without `--upgrader`, the second with `--upgrader <new timelock>`. Then check the new timelock by hand. On Base mainnet pass `--rpc` twice, with two providers.

   ```
   python3 tooling/check_upgrade_logic.py --chain <chainId> --rpc <url> --core <Core> --logic <logic> \
     --library AycLib=<address> --library AirlockLib=<address> --library WaterfallLib=<address> \
     --library TerminationLib=<address> --library OtcLib=<address> --library GuarantorLib=<address> \
     --library VARQLib=<address> --library MintLib=<address>
   ```

6. Owner Safe: queue both `upgradeToAndCall` calls in one `scheduleBatch`. Publish the operation id, both logic addresses and the new timelock. Do [Before you execute](#before-you-execute).
7. Guardian Safe: after the delay, run `executeBatch`. Then confirm that `upgrader()` on the proxy reads the new timelock.

`test/CoreUpgrade.t.sol` runs this shape with a stub as the first logic. Never install a stub: it has no core functions.

## Upgrade a hook

Every hook is a `BeaconProxy`. Each kind of hook has one `HookBeacon`, which names the logic that all its proxies run. The upgrade timelock upgrades a hook with `upgradeTo(<logic>)` on its beacon. The roles and the delay are the same as for the core. **There is no upgrade script yet.** [Check before you queue](#check-before-you-queue) covers new hook logic.

Find a beacon:

- ssAMM: `cast call <factory> "ssammBeacon()(address)"`
- VARQ: `cast call <factory> "varqBeacon()(address)"`
- vpAMM: the factory has no getter for it. Read the ERC-1967 beacon slot of the vpAMM hook (`vpammHook()` on the factory). The address is the last 20 bytes of `cast storage <vpammHook> 0xa3f0ad74e5423aebfd80d3ef4346578335a9a72aeaee59ff6cb3582b35133d50`. The genesis record also holds it.

In the genesis record, `ssAMMHook`, `VARQHook` and `vpAMMHook` are the first logic contracts. The vpAMM hook that the pools use is `vpammHook()` on the factory.

Before you queue:

1. Build from a release tag. One upgrade changes that hook for every currency at once, so test the new logic on a fork against every live currency.
   For a fix whose code would show a live bug, follow [Security fix](#security-fix-keep-the-code-private-until-it-runs) instead, with the beacon as the target and `upgradeTo(<logic>)` as the call. Search for the salt from a random start, because the address must carry the permission bits.
2. Add new variables only after the last one. An upgrade calls nothing on a proxy, so the new logic must read zero as a valid value of each new variable. Check the layout with `tooling/check_storage_layout.py`, as in [Before you queue](#before-you-queue).
3. Keep every function that the core, the keeper, the lens and the factory call, and `initialize(bytes)`. Without `initialize(bytes)` the beacon cannot deploy a new hook.
4. vpAMM: keep `reserves`, `priceReserves`, `deposit` and `withdraw` as the core calls them. The ERC-6909 claims of the hook must never fall below its reserves.
5. VARQ: in a swap, the core syncs and pays, and the hook settles. An upgrade that changes this split must change the core and the hook in one timelock batch.
6. Deploy the logic contract against the same core. Its address must carry the permission bits of the beacon. [The check](#check-before-you-queue) proves its constructor values.

Queue and execute as in [Queue, watch, execute](#queue-watch-execute), with the beacon as the target and `upgradeTo(<logic>)` as the data. If the upgrade can move a price or theta, pause first and send the execute privately. Sign the Safe transaction with `safeTxGas = 0` and `gasPrice = 0`. Then an execute that the beacon refuses uses no Safe nonce. The beacon refuses one inside a v4 lock.

After the execute:

- Confirm `implementation()` on the beacon.
- Run `deploy-currency-hooks`, `sign-issuer-permit` and `propose-currency-admission` only from the tag that built the live logic.
- Run `make verify-genesis` from the new tag. It reads all three beacons.

If the new logic changes the ssAMM curve:

1. In the rehearsal, compare theta before and after for each live currency. A wrong invariant D gives no error. Too high hides a breach, and too low opens a public close.
2. Compare `genesisDOf` with the seed on the fork before an admission, and on the live chain right after it. The core writes it once, so a wrong value stays after the hook is repaired.
3. If `invariantD` reverts after the upgrade, the Guardian pauses the currency at once. Renew the pause before it ends. A pause holds the breach clock still, but it also refuses the Guarantor deposit that would cure. After the repair, read how much of the grace window is left. If it is too short for a cure, the Curator lowers the floor with `setThetaMin` before the Guardian releases the pause.
4. One hook that reverts on `invariantD` also stops `deposit`, `mint` and `fulfillEpoch` on the vault for every currency, so no new redemption epoch is priced. It stops trades and Guarantor deposits and withdrawals on its own currency. Redemption requests, claims on an epoch already priced and funded, and the co-signed close still work. A pause of that currency does not reopen the vault.

## Upgrade the oracle

`OracleGate` and `OracleZk` each run behind an `ERC1967Proxy`. The upgrade timelock upgrades each one with `upgradeToAndCall(<logic>, <data>)` on its proxy. The roles and the delay are the same as for the core. **There is no upgrade script yet.** [Check before you queue](#check-before-you-queue) covers new oracle logic.

Find the proxies:

- `OracleGate`: `cast call <factory> "oracleGate()(address)"`
- `OracleZk`: `cast call <OracleGate> "zk()(address)"`

In the genesis record, the `OracleGate` and `OracleZk` entries are the first logic contracts, not the proxies.

Before you queue:

1. Build from a release tag. One upgrade changes the oracle for every currency at once, so test the new logic on a fork against every live currency.
   For a fix whose code would show a live bug, follow [Security fix](#security-fix-keep-the-code-private-until-it-runs) instead, with the `OracleGate` or `OracleZk` proxy as the target and `upgradeToAndCall(<logic>, <data>)` as the call.
2. Add new variables only after the last one. Do not add a field to `OracleGuardParams`, and do not move, rename or remove a member of `SourceDateFormat`. Check the layout with `tooling/check_storage_layout.py`, as in [Before you queue](#before-you-queue).
3. Keep every function that the core, the factory, the keeper, the lens and the other oracle contract call. `test/PeripheryAbi.t.sol` holds those selectors of `OracleGate` and `OracleZk`. Each currency holds the gate's address as its rate source. `rate`, `isStale` and `isPending` must never revert. A revert in `rate` stops `expansion`. A revert in `isStale` or `isPending` stops `expansion` only for a currency with a posted forward OTC price. Any of the three can stop exits of a currency with a posted reverse OTC price. To end those OTC reads, the Allocator sets both OTC prices to zero.
4. Compare `Deploy.bindOracleGate` with the live release. For each new or changed gated function of the gate, the Admin Safe sends `setTargetFunctionRole(<OracleGate>, [<selector>], <role>)` before the execute ([Gated functions](#gated-functions)). If `RateProofRequestParams` changes, upgrade both proxies in one `scheduleBatch`.
5. Deploy the logic contract against the same core: `OracleGate(<Core>)` or `OracleZk(<Core>)`. [The check](#check-before-you-queue) proves its constructor values.
6. `<data>` is `0x`, or the call that fills [new state](#new-state).
7. Rehearse the exact Safe batch on a fork of the live chain at the latest block.

Queue and execute as in [Queue, watch, execute](#queue-watch-execute), with the proxy as the target. If the upgrade can change a rate, pause first and send the execute privately. Sign the Safe transaction with `safeTxGas = 0` and `gasPrice = 0`. A proxy refuses an upgrade inside a v4 lock, and `OracleZk` also refuses one while `publishRate` runs.

An upgrade keeps the live rate, a pending print and the stored print that the old logic took. A pending print goes live at most one hour after the gate accepted it, also during a pause. If the upgrade fixes how a proof is judged:

1. The Guardian pauses first. The Curator schedules `bindProofRequest` for each currency, early enough to run right after the execute.
2. Run each `bindProofRequest` right after the execute. A rebind drops the stored print, and a pending print that still waits.
3. Release the pause only when `rate`, `isPending` and `latestPrint` are right. A wrong rate that is already live needs a new print or a re-anchor.

If the new `OracleZk` logic changes the proof format:

- The feeder must send the new format from the execute on. Logic that also reads the old format avoids a gap.
- If the request itself changes, the Curator rebinds each currency after the execute ([Rebinding a proof request](../../../script/README.md#rebinding-a-proof-request)). A rebind drops a pending print that still waits.
- If the old format already stopped working, pause first. The oracle holds its last rate until the new logic runs. After a long gap, the first print can fall outside the band of that rate: see [Re-anchoring the oracle after a large step](../../../script/README.md#re-anchoring-the-oracle-after-a-large-step).

Do not deploy a new `OracleGate` for a live deployment. The factory keeps the old one, and a new gate has no record of past prints.

After the execute:

- Confirm the logic address in the proxy: `cast storage <proxy> 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc`.
- Read `rate` and `isStale` on `OracleGate` for each currency. Then watch one publication land.
- Run `make verify-genesis` from the new tag.

## Upgrade the vault

`VifiUSDC` runs behind an `ERC1967Proxy`. The proxy holds the depositors' shares, the redemption queue and the users' USDC approvals. The upgrade timelock upgrades it with `upgradeToAndCall(<logic>, <data>)` on the proxy. The roles and the delay are the same as for the core. **There is no upgrade script yet.** [Check before you queue](#check-before-you-queue) covers new vault logic.

In the genesis record, the `VifiUSDC` entry is the first logic contract. `<VifiUSDC>` is the proxy: the `ERC1967Proxy` entry whose first constructor argument is that logic contract. Use the proxy, never the logic contract.

An upgrade reaches all that the vault holds. New logic controls share balances, the redemption queue and every standing USDC approval to the vault. The delay is notice, not a guaranteed exit. At the launch timing, a redemption requested after the queue cannot be priced before the upgrade can run: the cooldown and the mainnet delay are both 7 days. A global pause also stops claims.

Before you queue:

1. Build from a release tag. Test the new logic on a fork with the live queue, part funded and part claimed epochs included.
   For a fix whose code would show a live bug, follow [Security fix](#security-fix-keep-the-code-private-until-it-runs) instead, with the vault proxy as the target and `upgradeToAndCall(<logic>, <data>)` as the call.
2. Add new variables only after the last one. Keep every variable, and keep the member order of `Epoch`: a new member goes at its end. Check the layout with `tooling/check_storage_layout.py`, as in [Before you queue](#before-you-queue).
3. Keep the meaning of what is stored. `pE` and `highWaterMark` are WAD USDC per share. `obligation` and `paid` are USDC with 6 decimals. Shares have 18 decimals. Never recompute a price that is already fixed. Epochs must still settle in order, and `claimHead` only moves forward. The shares of an open request stay held by the vault.
4. Keep the reserved cash in step with the core. The core holds it as `aResU`, and the vault's epoch records say who it is for.
5. Keep the permit domain (name `ViFi USDC`, version `1`), the operator approvals, the allowances and the permit nonces.
6. Keep the pause check on every door, claims included.
7. Keep `fees()` with its four values and `eligibleUnstruckEpoch()`, which the core calls before each depth move. Keep the selectors of `setFees` and `setEpochTiming`, which carry the roles. `test/PeripheryAbi.t.sol` holds the four selectors. If a function that both the core and the vault use changes, upgrade both in one `scheduleBatch`.
8. If the fee maths changes, the Owner settles the fees first with `setFees`, before any pause: it reverts during a global pause. It also reverts while a venue loss is not marked, so call `markYield` first in that case. For the time after that call, the new logic's migration must accrue with the old maths, or the Owner accepts the new maths.
9. Compare `bindVault` in `src/VifiGovernance.sol` with the live release. For each new or changed gated function, the Admin Safe sends `setTargetFunctionRole(<VifiUSDC>, [<selector>], <role>)` before the execute ([Gated functions](#gated-functions)).
10. Deploy the logic contract against the same core, USDC and governance: `VifiUSDC(<Core>, <USDC>, <VifiGovernance>)`. The proxy checks only the logic's kind and core. [The check](#check-before-you-queue) proves all three values.
11. `<data>` is `0x`, or a `reinitializer(2)` or later function of the new logic. Gate it on the upgrader. It must not be `nonReentrant`, because `upgradeToAndCall` holds the vault's reentrancy guard.
12. Rehearse the exact Safe batch on a fork of the live chain at the latest block.

Queue and execute as in [Queue, watch, execute](#queue-watch-execute), with the proxy as the target. If the upgrade can change the share price or a claim, pause first and send the execute privately. Sign the Safe transaction with `safeTxGas = 0` and `gasPrice = 0`. The proxy refuses an upgrade inside a v4 lock and while a guarded vault function runs. It accepts one during a global pause.

After the execute:

- Confirm the logic address in the proxy: `cast storage <VifiUSDC> 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc`.
- Read `name()`, `totalSupply()`, `totalAssets()`, `outstandingObligationTotal()`, `fundingShortfall()` and `settlementEpochIndex()`. Compare them with the values from before.
- Run `make verify-genesis` from the new tag.

## Change a Safe on the timelock

Timelock roles are separate from `VifiGovernance`. Replacing a Safe there leaves the old Safe on the timelock.

1. Owner Safe: queue one `scheduleBatch` on the timelock that calls `grantRole` for the new Safe and `revokeRole` for the old one, for each role it holds.
2. Current Guardian Safe: execute it after the delay. Do this before the old Safe is retired.

Only the current executor can run a change of executor, and it can also cancel it. If the Guardian Safe is lost or hostile, no upgrade can ever run. If the Owner Safe is lost, nothing can be queued.
