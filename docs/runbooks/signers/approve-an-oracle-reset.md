# Approve an oracle anchor reset

**For:** signers on the Guardian Safe.
**You need:** a browser, your hardware wallet, and the request from the proposer. You do not need an engineer to sign.
**Checked against:** `main` at the commit that adds `approveAnchorReset`. A chain whose `OracleGate` predates it has no such function.

A currency's rate can step further than the band lets a print through (at most 25%). The oracle then holds its last rate and the currency turns stale. The Curator Safe can adopt the new proven print with `OracleGate.resetAnchor`, but only after the Guardian Safe has approved that currency and that price range. The two Safes are independent: neither can move the rate alone. This page is the Guardian's half. The full procedure is "Re-anchoring the oracle after a large step" in [`script/README.md`](../../../script/README.md).

## Quick reference

| | |
|---|---|
| Who decides | The Guardian signers, by signing. Any one of them can propose the approval and queue it; it runs once the Guardian Safe's threshold of signers have signed. |
| Contract and function | `OracleGate`, `approveAnchorReset(currencyId, minPrint, maxPrint)`. The `OracleGate` address is in the [deployment record](../../../deployments/84532.md). Where the record shows the gate behind an `ERC1967Proxy`, use the proxy, not the logic contract. |
| Delay | None. |
| What it covers | One currency and one exact range. The Curator's `resetAnchor` must name the same currency and the same two numbers, or it reverts. |
| How long it lasts | Seven days from the block that executes it. The reset that uses it ends it. A new approval of the same currency replaces it and restarts the seven days. |
| What it does not do | It adopts no print and moves no rate. The Curator Safe's `resetAnchor` does that, with the print the oracle stores when it executes. |
| Withdraw | Approve the currency again with `minPrint` and `maxPrint` both 0. No print lies in that range, so the Curator's call reverts. The gate emits `AnchorResetApproved` for it too, with both numbers 0: monitors must read `minPrint == maxPrint == 0` as a withdrawal, not an approval. |
| After a change of Guardian or Curator | An approval belongs to the currency, not to the signer who gave it. It stays usable for its seven days after a handover. |

## Before you sign

The range is the check you provide. The reset adopts any proven print inside it, so a wide range lets the Curator adopt whatever the source publishes inside that range.

1. Open the official source of the currency's rate yourself, from the currency's config file or the proposer's link, and read today's rate.
2. Check that the proposer's range is tight around that rate. Values are fiat per USD with 18 decimals: 1,320.5 fiat per USD is `1320500000000000000000`. `minPrint` must not exceed `maxPrint`.
3. Check that the currency is the one in the request: `currencyId` is the keccak256 of the currency name, for example the hash of `KES`.
4. Ask the Curator signers to confirm they will call `resetAnchor` with the same two numbers. The call must be inside the seven days. If the Curator has a delay, you can approve after it schedules the call, so the approval cannot lapse while the call waits.

Then follow the checklist in [How to check and sign a ViFi Safe transaction](how-to-sign.md). Each call goes to `OracleGate` with value 0, and decodes as `approveAnchorReset` with the arguments above.

## Confirm it took effect

1. The transaction shows **Success** on the block explorer, with an `AnchorResetApproved` event from `OracleGate`: the currency, the two numbers and the second at which the approval expires.
2. Post the transaction hash in the channel and tell the Curator signers.
3. After the reset, an `AnchorReset` event follows from the same `OracleGate`. Its rate must lie inside your range. `resetApproval(currencyId)` on `OracleGate` then reads zero in `approvedAt`.

## If the reset should not happen

- Before the Curator schedules it: do not approve.
- After the approval, before the reset: approve the currency again with `minPrint` and `maxPrint` both 0, so the Curator's call reverts. If the Curator has scheduled the call, [cancel it](cancel-a-scheduled-action.md) as well.
- A scheduled Curator reset with no approval from you reverts when it executes. Do not approve what you did not see announced.

## After a change of Guardian or Curator

An approval is kept per currency, so one given by a Guardian that has since been removed still stands, and a newly appointed Curator can use it. When a Guardian or Curator role changes hands, the new Guardian Safe reads `resetApproval(currencyId)` on `OracleGate` for each currency (Read Contract on the block explorer). A non-zero `approvedAt` less than seven days old means an approval stands. If you did not give it, withdraw it: approve that currency with `minPrint` and `maxPrint` both 0. The withdrawal event looks like an approval with both numbers 0.
