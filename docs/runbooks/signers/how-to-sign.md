# How to check and sign a ViFi Safe transaction

**For:** every signer on a ViFi Safe (Admin, Owner, Curator, Allocator, Guardian).
**You need:** a browser, your hardware wallet, and the request message from the proposer. You do not need this repository, a terminal, or any code.
**Checked against:** `main` at `9955d46`, Base Sepolia.

Read this page once in full. After that, each time you sign, work down [the checklist](#the-checklist).

## Quick reference

| | |
|---|---|
| Who builds transactions | A proposer, who is an engineer. Proposers build every ViFi transaction, simulate it, and post it to the signers. If you want to build one yourself, follow [Prepare and post a ViFi Safe transaction](../operators/prepare-a-safe-transaction.md). You do so at your own risk. |
| Where you sign | Safe{Wallet}, <https://app.safe.global>, on the network named in the request |
| What you compare | The hashes in the request against the hashes on your hardware wallet. If any one differs, do not sign. |
| Who executes | Any signer, once enough signers have signed. The executing signer pays the gas. |
| Delays | Only the Curator is delayed. A delayed Curator action is signed twice: once to schedule it, and once to execute it after the delay. Base Sepolia rehearses mainnet, so it uses the same delay as mainnet: 1 day (the team's decisions of 2026-12-07 and 2026-12-10). A genesis starts at 0, and the delay applies once the Owner Safe has set it. The delay that counts is the one on the Curator role: ask the proposer for the `getAccess` read of the Curator Safe, and do not take it from this page. Two Curator calls are never delayed: `declareTermination`, which needs the Guardian's co-sign first, and `deployHubToHeadroom` above the Allocator's cap. |

### The Safes

Take each Safe's address from the Governance table at the top of the deployment record for the network ([Base Sepolia](../../../deployments/84532.md#governance)), never from a link in a message. Check the network as well as the address: the same address can exist on another network. A release can move a role to a new Safe, so check your bookmarks against the record after each release.

| Safe | What it does |
|---|---|
| Admin | The role table and the one-time wiring of the core. Appoints the Owner and the Guardian. Acts with no delay. |
| Owner | Appoints the Curator and the Allocator. Sets the vifiUSDC fees and collects the manager fee. Acts with no delay. |
| Curator | Admits currencies, lists, caps and delists yield venues (at most four), sets OTC floors (refused while the forward door is posted if they leave more than 25% of the provision of parked fiat to sell), a currency's theta floor, oracle settings and vault epoch timing, declares a termination. Resets an oracle anchor only after the Guardian has approved the range. |
| Allocator | Moves capital between idle, the hub and the venues. Adds and removes pool depth. Sets the OTC desk's door prices: a price of zero turns a door off. A reverse price below the oracle rate plus the opening premium, less four fees, is refused, and so is a non-zero post while the fee is under 20 bps, the rate is stale or the capacity is over 25% of the provision. Acts with no delay. |
| Guardian | Pauses the protocol or one currency. Cancels a scheduled Curator or Allocator action. Co-signs a termination, only while that currency is paused ([Terminate a currency](../operators/terminate-a-currency.md)). Approves an oracle anchor reset ([Approve an oracle anchor reset](approve-an-oracle-reset.md)). Acts with no delay. |

The Safe's home screen shows how many signatures it needs, for example "2/3". Read it there, since the Safe's signers can change it.

The ViFi contracts each Safe calls are listed in the deployment record for the network: [Base Sepolia](../../../deployments/84532.md). Use the current deployment at the top of the record, not an older deployment further down. Keep it open while you sign.

## Before you start

- **The request.** A proposer posts each transaction in the signers' channel. A request that you can sign has all of these:
  - which Safe and which network,
  - what the transaction does, in one or two sentences, and the runbook it follows,
  - the Safe nonce,
  - each call in order: the contract, the function, and the arguments,
  - the three hashes: domain hash, message hash and safeTxHash.

  If any of these is missing, ask the proposer for it before you open the Safe. If the request came through any other channel, or from someone who is not a known proposer, do not act on it. Report it ([If something is wrong](#if-something-is-wrong)).
- **Your wallet.** Connect your hardware wallet, unlock it, and open the Ethereum app. Update its firmware ahead of time, not during an emergency.

## Step 1: Open the right Safe

1. Go to <https://app.safe.global>. Type the address yourself or use a bookmark. Do not click a link in a message.
2. Open the Safe at its address in the [deployment record](../../../deployments/84532.md#governance). Check the network label and every character of the address.
3. Connect your hardware wallet. Safe{Wallet} must show you as a signer of this Safe.

## Step 2: Find the transaction

Open **Transactions → Queue**. Find the transaction whose nonce matches the request.

- **Stop if** a lower nonce is still waiting in the queue and the request did not mention it. A Safe runs transactions in nonce order, so the earlier one runs first.
- **Stop if** two queued transactions have the same nonce and the request did not say why. Only one of them can run.

## Step 3: Read what you are about to sign

Expand the transaction. For each call, check three things against the request:

1. **The contract (To).** It must be in the deployment record, under the name the request gives. Safe{Wallet} may show a contract name next to the address. Check the address itself, not the name.
2. **The function.** It must be the one the request names.
3. **The arguments.** Each value must match the request. Addresses must match in full. Check amounts digit by digit, because amounts carry decimals: 1 USDC is written `1000000` (6 decimals), and 1 of an 18-decimal token is written `1000000000000000000`.

### Two things that look alarming but are normal

- **A batch of two or more calls is sent as one delegatecall to Safe's MultiSendCallOnly contract.** Safe{Wallet} shows "Multisend" or "Batch" and lists the calls inside. This is the only delegatecall a ViFi transaction makes. MultiSendCallOnly refuses a delegatecall inside the batch, and the address depends on the Safe's version (the Safe's home screen shows it):

  | Safe version | MultiSendCallOnly |
  |---|---|
  | 1.5.0 | `0xA83c336B20401Af773B6219BA5027174338D1836` |
  | 1.4.1 | `0x9641d764fc13c8B624c04430C7356C1C7C8102e2` |
  | 1.3.0 | `0x40A2aCCbd92BCA938b02010E17A5b8929b49130D` or `0xA1dabEF33b3B82c7814B6D82A79e50F4AC44102B` |

- **A delayed Curator action calls `VifiGovernance`, not the contract it changes.** The first transaction calls `schedule(target, data, when)` and the second calls `execute(target, data)`, each with the real call inside it: a target address and its calldata. Check that inner target and call the same way as a direct one. The two transactions must carry the same inner call. A batch of several Curator calls schedules each call on its own.

### Stop and do not sign if

- the transaction makes a delegatecall to anything other than the MultiSendCallOnly in the table above,
- a contract is not in the deployment record, or it is not the contract the request names,
- the batch has more calls, fewer calls, or calls in a different order than the request,
- any call sends ETH (a value above 0). No transaction in these runbooks does,
- the transaction changes the Safe itself (adds or removes a signer, changes the threshold, enables a module, sets a guard or a fallback handler) and the request does not say so,
- the Safe{Wallet} screen shows a warning you do not understand.

## Step 4: Compare the hashes, then sign

This step protects you if the Safe{Wallet} website is compromised. A compromised site can show you the right transaction and send a different one to your wallet. Your wallet's screen is the only one you can trust.

1. In the transaction, open **Advanced details** (or **Transaction details**). Safe{Wallet} shows the domain hash, message hash and safeTxHash. Check all three against the request.
2. Click **Sign**. Your hardware wallet shows either the domain hash and message hash, or the safeTxHash.
3. Compare every character on the device with the request.
4. If all of them match, approve on the device. If any one differs, reject on the device and report it.

The domain hash is fixed for a Safe on one network. If it differs, you are in the wrong Safe or on the wrong network. The message hash changes with each transaction and nonce.

## Step 5: Execute, and confirm the result

**Signed is not executed.** A transaction with all its signatures waits in **Queue** and changes nothing on ViFi until someone executes it. Some wallets sign by sending an on-chain approval to the Safe (`approveHash`). The explorer then shows **Success** for that approval, and the batch has still not run. The batch has run only when Safe{Wallet} shows it under **Transactions → History**.

Once the Safe has enough signatures, any signer can execute. Agree in the channel who will do it, so two signers do not pay gas for the same transaction.

1. Click **Execute** and confirm on your hardware wallet. This sends an ordinary transaction to your Safe, so the device shows the Safe's address, not the hashes. Check that it is your Safe. If you are also the last signer, Safe{Wallet} asks you to sign and execute in one step: compare the hashes first, as in step 4.
2. Open the executed transaction on the block explorer ([Base Sepolia](https://sepolia.basescan.org)). It must show **Success**, sent to your Safe.
3. Post the on-chain transaction hash in the channel. The proposer checks that the protocol changed as planned and adds the transaction to the deployment record.

A transaction can show **Success** while the protocol is not in the state the request expected. The proposer's check after execution is what confirms it. If they report a problem, follow [If something is wrong](#if-something-is-wrong).

## If something is wrong

- **Do not sign. Do not execute.** If you have already signed, say so at once. Your signature cannot be taken back, but the transaction cannot run until the Safe has enough signatures.
- **Report it** in the signers' channel and to the contacts below. Say what you saw, which Safe, and the nonce. Do not delete the queued transaction, because others need to see it.
- **To cancel a queued transaction**, open it in Safe{Wallet} and click **Reject**. This queues an empty transaction with the same nonce. Once enough signers sign and execute the rejection, the original can never run. Until then, the original can still run if it already has enough signatures, so act quickly and tell the other signers.
- **If the Safe{Wallet} site is down or you think it is compromised**, do not use it. Wait for the contacts below to tell you which other interface to use.

### Contacts

| Who | How to reach them |
|---|---|
| Proposers (engineering) | TBD |
| Security contact | TBD |
| Signers' channel | TBD |

## The checklist

Use this each time you sign.

- [ ] The request came from a known proposer, in the signers' channel, and names the Safe, network, nonce, calls and three hashes.
- [ ] I opened the Safe from my own bookmark, on the right network, and the address matches the table.
- [ ] The nonce matches, and no unexplained transaction waits ahead of it.
- [ ] Every contract is in the deployment record and named as the request says.
- [ ] Every function and argument matches the request.
- [ ] The only delegatecall is to the MultiSendCallOnly for this Safe's version.
- [ ] No call sends ETH, and the transaction does not change the Safe itself unless the request says so.
- [ ] The hashes on my hardware wallet match the request, character for character.
- [ ] The transaction moved from Queue to History, the explorer shows Success, and I posted the hash of the execution, not of an approval.
