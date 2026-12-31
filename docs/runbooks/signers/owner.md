# Owner Safe: roles and fees

**For:** signers on the Owner Safe.
**You need:** a browser, your hardware wallet, and a request from a proposer, or this page for an urgent revoke.
**Checked against:** `main` at `9955d46`, Base Sepolia.

The Owner appoints and removes the Curator and the Allocator, sets the vifiUSDC fees and collects the manager fee. Each Owner action takes effect with no delay, and the Guardian cannot cancel it. Sign each one with that in mind. A core upgrade is the exception: it waits on the upgrade timelock, and the Guardian can cancel it (see [Upgrade the core](../operators/upgrade-the-core.md)).

## Quick reference

| Job | Contract | Function | Takes effect | Signing |
|---|---|---|---|---|
| [Remove a Curator or Allocator](#remove-a-curator-or-allocator) | `VifiGovernance` | `revokeRole(roleId, account)` | at once | fast path allowed |
| [Appoint a Curator or Allocator](#appoint-a-curator-or-allocator) | `VifiGovernance` | `grantRole(roleId, account, executionDelay)` | after the role grant delay | full process |
| [Change the Curator's delay](#change-the-curators-delay) | `VifiGovernance` | `grantRole(1, curator, newDelay)` | a rise at once; a cut after the difference | full process |
| [Set the vifiUSDC fees](#set-the-vifiusdc-fees) | `VifiUSDC` | `setFees(entry, exit, mgmt, perf)` | at once | full process |
| [Collect the manager fee](#collect-the-manager-fee) | `MetaVifi` | `collectManagerFee(to, amount)` | at once | full process |

| Role | `roleId` | Appointed by |
|---|---|---|
| Curator | `1` | Owner |
| Allocator | `2` | Owner |
| Guardian | `3` | Admin, not the Owner |
| Owner | `4` | Admin |
| Admin | `0` | Admin |

The Owner cannot appoint or remove the Guardian, the Owner or the Admin. A request that asks the Owner Safe to change roles `0`, `3` or `4` is wrong: stop.

The Owner Safe's address and the domain hash your device shows are in the Governance table of the [deployment record](../../../deployments/84532.md#governance).

"Full process" means [How to check and sign a ViFi Safe transaction](how-to-sign.md), with the hashes posted by a proposer.

## Remove a Curator or Allocator

**Use when** the Curator or Allocator Safe, or enough of its signers, may be compromised, or a holder must stop acting at once. Removing takes effect in the block that executes it.

**Who decides:** the Owner signers, by signing. Any Owner signer can propose a removal and queue it; it runs once the Owner Safe's threshold has signed. Engineers raise the problem with the Owner signers.

**What stops when the role is gone.** Check this before you remove the only holder of a role.

- **Without a Curator:** no venue listing, cap change or delisting, no currency admission, no change to OTC floors, a currency's theta floor, oracle settings or vault epoch timing, and no termination can be declared. Actions the removed Curator scheduled can no longer be executed by it.
- **Without an Allocator:** no capital moves between idle USDC, the hub and the venues, no pool depth changes, and no change to the OTC desk's door prices. A Curator can still defend a currency above the Allocator's cap.

Appoint a replacement afterwards ([Appoint a Curator or Allocator](#appoint-a-curator-or-allocator)).

### Steps

1. Post in the signers' channel: which role, which Safe, and why.
2. Open the Owner Safe from your bookmark at <https://app.safe.global>. **Apps → Transaction Builder.** Enter the `VifiGovernance` address from the [deployment record](../../../deployments/84532.md). Use the current deployment at the top of the record, not an older deployment further down.
3. Turn on **Custom data**, set the value to 0, and build the calldata from the row below. Replace `<address>` with the 40 characters after `0x` of that Safe's address in the [deployment record](../../../deployments/84532.md#governance):

   | Remove | Calldata |
   |---|---|
   | Curator Safe | `0xb7d2b1620000000000000000000000000000000000000000000000000000000000000001000000000000000000000000<address>` |
   | Allocator Safe | `0xb7d2b1620000000000000000000000000000000000000000000000000000000000000002000000000000000000000000<address>` |

   The calldata names the Safe being removed, so it differs on each network. Each row starts with `0xb7d2b162` (`revokeRole`), then the role id, then the Safe's address. The finished calldata is 138 characters long, with the `0x`.
4. **Create batch → Send batch**, after checking the device as below. Post the nonce and the hashes your device showed.

### Check and sign (fast path)

- [ ] The Safe is the Owner Safe, on the right network, opened from your own bookmark.
- [ ] One call, to `VifiGovernance`, value 0, no delegatecall.
- [ ] It decodes as `revokeRole`, with `roleId` 1 (Curator) or 2 (Allocator) and `account` the Safe you agreed to remove, with the full address in the deployment record.
- [ ] Your device shows the Owner Safe's domain hash from the deployment record, and the same message hash as the signer who queued it.

As with the pause, the fast path does not catch a compromised Safe{Wallet} site that shows every signer the same wrong transaction. The decoded-call checks are what cover that.

### Confirm

1. The transaction shows **Success** and a `RoleRevoked` event from `VifiGovernance`, with the role and the Safe.
2. On the explorer, `VifiGovernance` → **Read Contract** → `hasRole` with the role id and the Safe returns `false`.
3. Tell the removed Safe's signers, the Guardian signers and the proposers.

## Appoint a Curator or Allocator

**Use when** replacing a removed holder, or moving a role to a new Safe. A proposer posts the request; follow the full signing process.

The call is `grantRole(roleId, account, executionDelay)`. Check each argument:

- **`roleId`:** `1` for a Curator, `2` for an Allocator. Nothing else.
- **`account`:** the new Safe. Before signing, open it in Safe{Wallet} and check its signers and threshold against what the team agreed. An address that is not that Safe gets the role's full powers.
- **`executionDelay`:** seconds the holder must wait between scheduling and executing.
  - **Curator:** the agreed Curator delay (mainnet and Base Sepolia: 1 day, 86,400 seconds, the team's decisions of 2026-12-07 and 2026-12-10). Check the Curator's current delay first with `getAccess` (role id 1, the Curator Safe) and keep it unless the request says to change it. `VifiGovernance` refuses a Curator delay above 3 days (`MAX_CURATOR_DELAY`), so the agreed mainnet delay must be at most 3 days. **Stop if it is lower than the agreed delay.** A Curator appointed with 0 has no timelock, and the Guardian has nothing to cancel.
  - **Allocator:** `0`. The Allocator acts at once by design.

The new holder can act only after the role grant delay. Genesis grants every role with a role grant delay of 0. Mainnet and Base Sepolia set it to 1 day (86,400 seconds, the owner's ruling of 2026-12-15) with `make propose-set-role-delays`. A role grant delay above 0 takes effect five days after the Admin Safe calls `setGrantDelay`, and the role grant delay reads 0 until then. To see when a holder can act, read `VifiGovernance` → `getAccess` with the role id and the Safe: `since` is the time it takes effect.

**To move a role to a new Safe**, appoint the new one first, wait until its `since` has passed, check it can act, then remove the old one. In an emergency, remove first and appoint after.

**Confirm:** a `RoleGranted` event with the role, the Safe and the delay, and `hasRole` returns `true` with that delay once `since` has passed.

## Change the Curator's delay

The Curator's delay is the time the Guardian has to cancel a Curator action. Deployment grants the Curator with a delay of 0 and no config file holds a delay, so **the first request after deployment is this one**: the proposer builds it with `make propose-set-role-delays` (mainnet and Base Sepolia: 1 day, 86,400 seconds). Until it has run, the Curator acts with no delay. The role grant delay is not yours to set: it is the Admin Safe's call, `setGrantDelay` (mainnet and Base Sepolia: 1 day), and it applies five days after that call.

To change the delay, call `grantRole` again for the existing Curator, with the new delay:

- **A longer delay** takes effect at once.
- **A shorter delay** takes effect only after the difference: cutting 7 days to 2 days takes 5 days to apply.

Removing the Curator and appointing it again with a shorter delay skips that wait: the new delay applies after the role grant delay alone. So the Curator's delay holds only as long as the role grant delay does: the role grant delay should be at least as long as the Curator's delay. **Stop if a request removes and re-appoints the Curator in one batch**, unless the request says that is the purpose.

## Set the vifiUSDC fees

`setFees(entryFeeBps, exitFeeBps, mgmtFeeBps, perfFeeBps)` on `VifiUSDC` (the proxy, not the logic contract). All four are in basis points: 100 bps = 1%.

| Fee | Charged on | Largest allowed |
|---|---|---|
| Entry | each deposit | 100 (1%) |
| Exit | each redemption payout, at fulfilment | 100 (1%) |
| Management | the vault's value, per year | 200 (2%) |
| Performance | share-price gains above the high-water mark | 2000 (20%) |

- All four are set together. A request to change one fee must still show the current value of the other three: read them on the explorer, `VifiUSDC` (the proxy) → **Read as Proxy** → `fees`. It returns entry, exit, management and performance, in that order.
- Entry and exit must each be at least 25 bps. A lower entry fee reverts with `Vault__EntryFeeBelowDepthFloor` and a lower exit fee with `Vault__ExitFeeBelowDepthFloor`. Management and performance can be 0.
- A value above its cap reverts with `Vault__FeeAboveCap`.
- It reverts with `Vault__ProtocolPaused` while a global pause stands. A pause on one currency does not stop it. Queue it again after the pause ends.
- Fees earned before the change are charged at the old rates. The new rates apply from the block that executes it.
- Turning the performance fee on starts it from the higher of the high-water mark and the marked share price.
- With shares outstanding, the call marks venue yield first. It reverts with `Vault__LossNotMarked` while a venue loss waits to be marked: ask a proposer to run `realizeForLoss` on `VifiKeeper` first. Anyone can call it. If the loss stays pending after that (the pools could not raise it and the live currencies' equity covers it), the vault stays refused until the pending-loss window ends: `pendingLossWindow` (7 days) after `pendingLossSince`. The next `markYield` or `realizeForLoss` then terminates currencies in registry order until the loss is booked, and the mark after that reopens the vault. There is nothing to sign for that termination. The call also reverts if the gas left is too low for every venue read of the mark. After that revert, the executing signer sends it again with more gas.

**Confirm:** `fees` returns the four values as set.

## Collect the manager fee

`collectManagerFee(to, amount)` on `MetaVifi` pays out fees the vault has earned.

- **`to`:** who receives the USDC, normally the Owner Safe itself. It cannot be the zero address. **Stop if it is any other address** and the request does not explain why.
- **`amount`:** in USDC with 6 decimals (`1000000` = 1 USDC). It can be at most the fees booked so far: read `MetaVifi` → **Read Contract** → `tU`. A larger amount reverts with `Core__FeeExceedsPurse`.
- It runs during a pause, global or one currency's. The pause does not stop it.
- It waits behind the USDC reserved for fulfilled redemptions. While a reservation stands, the call reverts with `Core__ManagerFeeWaitsForReservation` if the float cannot cover it in full.
- If the USDC sits in a yield venue, the venue may keep a little when it pays out. The Vault bears that, not the fee: the float first, then the Vault's per-currency books. If those cannot bear it, the call reverts with `Core__FrictionExceedsFloat`. Collect a smaller amount, up to the core's own USDC balance (`ViFiLens` → **Read Contract** → `idleUSDC`), which pulls nothing from a venue, and collect the rest later.

**Confirm:** a `ManagerFeeCollected` event (its third value is the venue's friction), `tU` lower by `amount`, and the USDC in `to`.

## After every role change

When the Owner or the Guardian Safe changes, also move its roles on the upgrade timelock, before the old Safe is retired: see [Change a Safe on the timelock](../operators/upgrade-the-core.md#change-a-safe-on-the-timelock).

A proposer updates `[governance.<chainId>]` in `config.toml` and the Governance table in `deployments/<chainId>.md`, through a PR. Until then, the propose scripts build batches for the old Safe, and `make verify-genesis` reports the new holder as holding a role the config does not give it.

When the Curator or the Guardian changes, also clear any oracle anchor reset approval that stands. An approval is kept per currency, not per signer, so it survives the handover for up to seven days. The new Guardian Safe reads `resetApproval(currencyId)` on `OracleGate` for each currency and withdraws any it did not give: see [Approve an oracle anchor reset](approve-an-oracle-reset.md#after-a-change-of-guardian-or-curator).

### Contacts

| Who | How to reach them |
|---|---|
| Owner signers | TBD |
| Guardian signers | TBD |
| Security contact | TBD |
| Signers' channel | TBD |
