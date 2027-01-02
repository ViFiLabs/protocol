# Prepare and post a ViFi Safe transaction

**For:** proposers, the engineers who build every ViFi Safe transaction. A signer who builds their own follows this page too, at their own risk.
**You need:** a checkout of this repository, Foundry at the version `buildspecs/` pins, an RPC for the chain, and proposer or owner access to the Safe in Safe{Wallet}.
**Checked against:** `main` at `9955d46`, Base Sepolia.

The signers' side of every transaction is [How to check and sign a ViFi Safe transaction](../signers/how-to-sign.md). Your job is to hand them a transaction they can check against a request, with nothing left for them to work out.

## Quick reference

| | |
|---|---|
| What you produce | A transaction queued in the right Safe, and one request message in the signers' channel that matches it exactly. |
| What you never do | Sign for the signers, post a request whose hashes you have not computed, or queue a call you have not simulated. |
| Hashes | `make safe-tx-hash` gives the domain hash, message hash and safeTxHash. Signers compare these with their hardware wallets. |
| Delays | Only the Curator is delayed. A delayed Curator action is two transactions, schedule then execute, each with its own request. Base Sepolia and mainnet use the same delay, 1 day, once the Owner Safe has set it. Do not rely on that number: the propose scripts read the delay from the live Curator role (`VifiGovernance.getAccess(1, curatorSafe)`), and a hand-built batch must do the same. The Curator's `declareTermination` is not delayed. |
| Record | Every executed transaction goes into `deployments/<chainId>.md`. |

## Scripted and hand-built transactions

Some actions have a propose script. It checks the inputs against the chain's genesis record, simulates the calls as the Safe that sends them, and writes the Safe batch to `output/safe/<chainId>/`. Use the script whenever one exists.

| Action | Safe | Command | Runbook |
|---|---|---|---|
| Upgrade a contract, or cancel an upgrade | Owner and Guardian | `make propose-upgrade CORE=… UPGRADE=…`, `make propose-cancel-upgrade CORE=… OPERATION=…` | [Upgrade a contract](upgrade-the-core.md) |
| Admit a currency | Curator | `make propose-currency-admission KEEPER=… CURRENCY=… SSAMM_HOOK=… VARQ_HOOK=… SSAMM_SALT=… VARQ_SALT=…` | [`script/README.md`](../../../script/README.md), steps 5 to 7 |
| List a yield venue (Morpho Prime first, then sUSDS) | Curator | `make propose-list-adapter CORE=… ADAPTER=…` | [`script/README.md`](../../../script/README.md), step 3 |
| Step a venue's exposure cap or raise its gas caps | Curator | `make propose-step-adapter-cap CORE=… ADAPTER=… CAP=…` (or `READ_GAS=… WRITE_GAS=…`) | [`script/README.md`](../../../script/README.md), step 3 |
| Delist a venue | Curator | `make propose-delist-adapter CORE=… ADAPTER=…` | [`script/README.md`](../../../script/README.md), step 3 |
| Move a currency's theta floor | Curator | `make propose-set-theta-min CORE=… CURRENCY_NAME=… THETA_MIN=…` | [`script/README.md`](../../../script/README.md), step 3 |
| Set a currency's fee split | Curator | `make propose-set-alpha-bps CORE=… CURRENCY_NAME=… ALPHA_BPS=…` | [`script/README.md`](../../../script/README.md), step 3 |
| Rebind an oracle proof request | Curator | `make propose-rebind-proof-request ORACLE_GATE=… GOVERNANCE=… CURRENCY=…` | [`script/README.md`](../../../script/README.md), "Rebinding a proof request" |
| Retune an oracle guard | Curator | `make propose-retune-oracle-guard ORACLE_GATE=… GOVERNANCE=… CURRENCY=…` | [`script/README.md`](../../../script/README.md), "Retuning an oracle guard" |
| Set the Curator's delay (Owner batch) and the role grant delays (Admin batch) | Owner and Admin | `make propose-set-role-delays CORE=… CURATOR_DELAY=… ROLE_GRANT_DELAY=…` | [`script/README.md`](../../../script/README.md), step 1b |

A currency admission is scripted for a reason beyond convenience. `propose-currency-admission` recomputes each hook's CREATE2 address from the first-party initcode and the salt `deploy-currency-hooks` printed, and refuses a hook that only copies the getters of the real one. The Issuer's `sign-issuer-permit` runs the same recompute before it writes the permit that the Issuer signs. Never queue an admission batch written by hand without that check.

The core allows at most four listed venues. `propose-list-adapter` reads the venue's read and withdrawal gas caps from its own `[ayc.gas.<chainId>.<venue>]` row in `config.toml` and refuses a venue without one. A gas cap only rises. It reads the venue's maximum price age, freeze window and gain rate (`max_gain_rate_bps`, 1,000 to 5,000 bps a year, 2,000 at launch; the fastest one mark may book the venue's gain) from its own `[ayc.listing.<chainId>.<venue>]` row when it has one (sUSDS does) and from `[ayc]` otherwise. The gain rate is fixed at listing and cannot be stepped later. Deploy the sUSDS adapter with `make deploy-susds-adapter-simulate CORE=…` and then `make deploy-susds-adapter CORE=…`, after Morpho Prime is listed. From the second listing on, the proposal lists with the smaller of `[ayc].exposure_cap` and `[ayc.ramp].initial_bps` of the core's AUM read from the core, and prints a `WARNING:` when it holds the cap down. It refuses an sUSDS adapter while no venue is listed (list Morpho Prime first) and one whose premium bound is not `[ayc].susds_max_premium_bps`. If AUM falls before a delayed execute batch runs, the core refuses it: run the proposal again.

The sUSDS adapter refuses every deposit once sUSDS is priced above par by more than its premium bound, and withdrawals keep working. Compare `getConversionRate()` on the rate provider that PSM3 names (`rateProvider()`) with `1e27 * (10,000 + bound) / 10,000`. At the shipped 2,000 bps and the 3.80% savings rate read on 2026-12-06 the rate reaches 1.2 around 2028-10-22, if the savings rate holds. Before then, deploy a new adapter (`make deploy-susds-adapter`) with a new `[ayc].susds_max_premium_bps` from a release tag, list it with `make propose-list-adapter`, and delist the old one when it is empty.

Mark before you delist a closed venue that reads zero but still has a basis. Such a venue retires with its row, and the core checks its unbooked watermark against the whole rounding reserve. Two retirements with no mark between them can each pass that check, and leave the books a few raw USDC units above the USDC behind them. `propose-delist-adapter` prints a `WARNING:` for such a retirement but does not add the mark. Add `VifiKeeper.markYield()` (anyone may call it) by hand as the first call of the batch that runs the delisting, the execute batch for a delayed Curator, and simulate the whole batch ([Step 2b](#step-2b-hand-built-batch)). The mark books the venue's fall first, so the delisting leaves no gap. If the mark reverts, the batch reverts: find why before you delist.

Every other action has no script yet: the Guardian's pause, cancel, termination co-sign and oracle anchor reset approval (`approveAnchorReset`), the Allocator's capital moves and OTC door prices (see [Post the OTC desk's door prices](post-otc-door-prices.md) for the limits the setters enforce), the Owner's fees and appointments, the Admin's other role changes, and the Curator's other calls (OTC floors, vault epoch timing, the other oracle settings, `resetAnchor`, `declareTermination`). Build those by hand ([Step 2b](#2b-hand-built-batch)). `resetAnchor` reverts unless the Guardian Safe has approved the same currency and range with `approveAnchorReset`: build the Guardian's batch first and the Curator's second. Follow "Re-anchoring the oracle after a large step" in [`script/README.md`](../../../script/README.md), and give the Guardian signers [Approve an oracle anchor reset](../signers/approve-an-oracle-reset.md).

## Step 1: Prepare the checkout

1. Use a clean worktree at the release tag deployed on the chain, so the scripts check the chain against the code it runs. Then run `git submodule update --init --recursive`.
2. Set `RPC_URL_<chainId>` in `.env`. On Base mainnet, also set `CHECK_RPC_URL_<chainId>` to a provider from a different company. Each check then reads from both, and refuses if they disagree.
3. Take the contract addresses from `deployments/<chainId>.md`, which points to `broadcast/`. Never take an address from `output/`, a message, or memory.

## Step 2a: Scripted batch

Run the command from the table, with `CHAIN_ID=<id>`. The script sends nothing. It stops before it writes a batch if:

- an address is not in the chain's genesis record, or its code is not the build's,
- the Safe in `config.toml` does not hold the role,
- the simulation as that Safe reverts.

Read its output. It prints the Safe, the chain, the arguments and the path of each batch. A delayed Curator gets two files, `….schedule.curator.json` and `….execute.curator.json`. An immediate Curator gets one, `….curator.json`. Read any `WARNING:` line before you go on: for example, stepping a venue's cap to 0 closes it until the venue is emptied, delisted and listed again.

## Step 2b: Hand-built batch

1. Build each call's calldata with `cast`, from the function signature in the source:

   ```sh
   cast calldata "pause(bool,bytes32,uint256)" true 0x0000000000000000000000000000000000000000000000000000000000000000 86400
   ```

2. Simulate each call as the Safe, against the live chain:

   ```sh
   cast call --from <Safe> --rpc-url "$RPC_URL_<chainId>" <target> <calldata>
   ```

   A revert prints its error. Do not queue a call that reverts. For a batch whose calls depend on each other, simulate the whole Safe transaction in Safe{Wallet} as well ([Step 3](#step-3-queue-it-in-the-safe)).
3. A Curator call on a chain with a Curator delay is not sent to its target. Wrap it. The schedule transaction calls `schedule(target, data, 0)` on `VifiGovernance`, where a `when` of 0 means the earliest time. The exception is a write-down of a silent venue: schedule it so that it becomes valid at `silentSince + freezeWindow - 1 day` (`WRITE_DOWN_LEAD`), with `silentSince` read from storage as [read-core-state](read-core-state.md) says, and `freezeWindow` from `MetaVifi.admissionParams(venue)`, as [Step 3 of the write-down runbook](write-down-a-silent-venue.md#step-3-schedule-the-write-down-for-the-day-it-is-admitted) says. The execute transaction calls `execute(target, data)` after the delay. Build one `schedule` call for each inner call.
4. In Safe{Wallet}, open the Safe → **Apps** → **Transaction Builder**. For each call, enter the target address, turn on **Custom data**, and paste the calldata. Use custom data, not the ABI form: the hash tool reads the raw calldata in the batch file, and the ABI form leaves it empty.
5. Save the batch, then download its JSON into `output/safe/<chainId>/`. The hash tool needs this file.

## Step 2c: The price band of an `addDepth`

**Applies to** the Allocator's `VifiKeeper.addDepth(id, usdcFromHub, minSqrtPriceX96, maxSqrtPriceX96)`. **Checked against:** the branch that moves the vpAMM into its hook ledger (protocol issue #510), before its release tag.

Before the lock opens, the keeper reads the vpAMM's price from the hook and turns it into a `sqrtPriceX96`. If it is outside the inclusive band, the call reverts with `Keeper__PoolPriceOutOfBand(sqrtPriceX96, minSqrtPriceX96, maxSqrtPriceX96)` and nothing moves.

**Rule: set the band tight around the price you intend to add at, and keep it within the limit of 100 bps of the square-root price (`AUDIT_READINESS.md` section 8). Never use `1` to `type(uint160).max`.** `AUDIT_READINESS.md` does not say whether 100 bps is the whole band or each side. Keep `max` minus `min` at or below 100 bps of the price, which meets either reading.

Why: an `expansion` or a `contraction` by any user moves the vpAMM's price, and the call adds depth at whatever price it finds. A wide band accepts a price that a trade moved just before the call. A tight band refuses the call with `Keeper__PoolPriceOutOfBand` and spends nothing.

### Read the live price

The vpAMM's price is the ratio of the hook's two reserves, in the key's currency order. Take the vpAMM's pool id from the deployment record and read the pair the price is taken from:

```bash
cast call <vpammHook> "priceReserves(bytes32)(uint256,uint256)" <poolId> --rpc-url "$RPC_URL_<chainId>"
```

`<vpammHook>` is the factory's `vpammHook()`, not the `vpAMMHook` in the record.

It returns `reserve0` and `reserve1`. The keeper's value is `sqrtPriceX96 = floor(sqrt(floor(reserve1 * 2^192 / reserve0)))`. Compute it with `python3 -c "from math import isqrt; print(isqrt(<reserve1> * 2**192 // <reserve0>))"`. The PoolManager's own `slot0` for this pool holds the opening price and never moves, so do not read it.

### A pool with real depth (the usual case)

1. Read the live price just before you propose.
2. Centre the band on it, within the 100 bps limit. Normal trading between your reading and the Safe's execution then stays inside the band.
3. Write the band and the price it is centred on in the request message ([Step 5](#step-5-post-the-request)). Signers check the band against that reading.

### A pool that holds only dust, or nothing

After a `removeDepth` leaves a pool with under 1e12 units on either leg, or empty, `priceReserves` returns the pair the pool held before that removal, not its dust. The price therefore does not follow a trade on the dust, and the read above is the price to centre the band on. A deposit that lifts both legs to 1e12 units or more ends this and the price follows the reserves again. The `addDepth` that does it is priced at the held pair.

### After a refusal

A refused `addDepth` means a trade moved the price outside your band between your reading and the execution. Read again, centre a new band on the new price, and propose again. Do not widen the band to make the call pass.

### Cost of an add

The 7-day cooldown after a depth move is shared by every currency, because the core keeps one `depthNextAt`. An add so small that it buys no liquidity changes nothing, and it still starts the cooldown. A reverted call does not. A bad add can be unwound with `removeDepth`, but the unwind waits for the cooldown, and the cooldown also holds back depth moves on every other currency.

## Step 3: Queue it in the Safe

1. Open the Safe from its address in `deployments/<chainId>.md`, on the right network.
2. Connect a wallet that can propose to this Safe: one of its owners, or a proposer added under **Settings → Setup**. A proposer queues a transaction without signing it.
3. **Apps → Transaction Builder**, drag in the batch JSON, and check each call against the script output or your Step 2b calls.
4. Create the batch. Run **Simulate** if Safe{Wallet} offers it.
5. Leave the gas fields and the refund settings at their defaults (0 and the zero address). The hashes in Step 4 assume them.
6. Note the nonce Safe{Wallet} gives the transaction. Then submit it. As an owner, submitting adds your signature; that is fine only if you are meant to be one of the signers.

## Step 4: Compute the hashes

```sh
make safe-tx-hash CHAIN_ID=<id> BATCH=output/safe/<id>/<name>.json SAFE_NONCE=<nonce>
```

The tool rebuilds the transaction from the batch file and the nonce, and prints the domain hash, message hash and safeTxHash. Open the queued transaction in Safe{Wallet}, expand **Advanced details**, and check all three against the tool's output.

- A batch of two or more calls goes as a delegatecall to the MultiSendCallOnly for the Safe's version. For Safe 1.3.0 the tool prints two candidates, one for each of its two MultiSendCallOnly deployments. Use the one whose address matches the transaction's **To** in Safe{Wallet}.
- **If the hashes differ, do not post the request.** Either the queued transaction is not the batch you built, or the nonce or gas fields differ. Find out which before anything else.

## Step 5: Post the request

Post one message per transaction in the signers' channel, in this shape. Signers check every line of it, so leave nothing out.

```text
Safe:      Curator, <Safe address>
Network:   Base Sepolia (84532)
Nonce:     9
What:      Step the venue's exposure cap to 250,000 USDC.
Runbook:   docs/runbooks/… (or script/README.md step 3)
Delay:     none (or: schedule; execute no earlier than <UTC time>)

Calls:
  1. MetaVifi <address>
     stepAdapterCap(venue 0x…, newCap 250000000000, readGas 0, writeGas 0)

Domain hash:  0x…
Message hash: 0x…
safeTxHash:   0x…

Built from: <commit or release tag>, simulated OK at block <n>.
```

Write amounts in raw units and in words, as above (250,000 USDC is `250000000000` at 6 decimals). A gas cap of 0 leaves that cap as it is. Name each contract the way the deployment record names it, and fill in each address from the current deployment at the top of the record on the day you post.

## Step 6: A delayed Curator action

1. Post and run the schedule transaction as in Steps 3 to 5. Its request gives the earliest time the execute transaction can run.
2. The delay is the Guardian's window to cancel. Tell the Guardian's signers what was scheduled.
3. When the delay has passed, check again that the action is still right. An input that was correct at schedule time can be stale days later: for a currency admission, the opening rate must still match the oracle source.
4. Queue the execute batch and repeat Steps 4 and 5 for it. Its inner calls must be the same as the scheduled ones, or it reverts.
5. A scheduled operation expires if no one executes it within the execution window that `VifiGovernance` was deployed with. The window is `admission_execution` in `config.toml` (86,400 seconds, 1 day) and the contract allows at most 7 days. After that, it has to be scheduled again. Read the window from `VifiGovernance.expiration()`.

## Step 7: After execution

1. Check that the Safe executed the batch: its nonce went up by one (`cast call <Safe> "nonce()(uint256)"`), and the transaction emits `ExecutionSuccess`. A transaction that only emits `ApproveHash` is a signature, and the batch still waits in the queue. Then read the state the action should have changed. The runbook for the action lists the reads, for example `MetaVifi.navLP(id)` after an admission.
2. Record it in `deployments/<chainId>.md`: the Safe, the Safe transaction hash, the on-chain transaction hash, the chain ID, the target of each call, any address it created, and the result you observed. For a delayed action, record both the schedule and the execute transactions. Open a PR for the record.
3. Reply to the request with the on-chain transaction hash and the result.

## If something goes wrong

- **The script or the simulation fails.** Nothing is queued, so nothing needs undoing. Read the error. Do not work around a failing check: each one stands for a real condition on-chain.
- **The hashes do not match (Step 4).** Do not post. Reject the queued transaction in Safe{Wallet} and start again from Step 3.
- **A signer reports a mismatch.** Stop. Treat it as a possible compromise of the Safe{Wallet} site or a machine until you know otherwise. Tell the other signers not to sign, then reject the transaction: a rejection is an empty transaction at the same nonce, and once it executes the original can never run.
- **Execution reverts.** With the gas fields at 0, a Safe transaction whose call fails reverts as a whole. The nonce is not used and the transaction stays queued. Find the cause with `cast run <tx hash>`, or simulate it again. Then either fix the state or reject the transaction and propose a new one.
- **The wrong transaction executed.** Follow the runbook for the action it took. For an action that needs to be stopped, the Guardian can pause the core or one currency, but a pause stops only the doors listed in [Emergency pause](../signers/emergency-pause.md). The Owner Safe can remove a Curator or Allocator at once. Escalate to the security contact.
