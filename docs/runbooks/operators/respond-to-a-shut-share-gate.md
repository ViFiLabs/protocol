# Respond to a shut share gate

**For:** proposers, the engineers who watch the protocol. The Curator and the Guardian decide any termination.
**You need:** an RPC URL for the network, `cast`, and the [deployment record](../../../deployments/) for the `MetaVifi`, `VifiKeeper` and `VifiUSDC` addresses. `MetaVifi` and `VifiUSDC` are proxies: use each proxy, never the logic contract.
**Checked against:** the code at commit `629eecb` (`origin/main`).

The share gate is `MetaVifi.terminationPending()`. While it reads `true`, the vault refuses `deposit`, `mint` and `fulfillEpoch` with `Vault__TerminationPending`, and `maxDeposit` and `maxMint` read zero. The gate terminates no currency. A holder who cycles one currency's theta can hold the gate shut with no termination due. The cost is liveness only: no funds move. Against a holder who keeps cycling, only a governance termination ends it. [Section 8 of `AUDIT_READINESS.md`](../../../AUDIT_READINESS.md) describes the cycle.

## Quick reference

| | |
|---|---|
| Symptom | `terminationPending()` reads `true`, `maxDeposit` reads `0`, or `fulfillEpoch` reverts with `Vault__TerminationPending`. |
| Alert | The gate reads `true` for more than two grace windows with no co-sign in force, or an eligible epoch that `fulfillEpoch` refuses while the gate is shut. |
| Ends it | No live currency meets a case in the next section, or governance terminates the cycled currency. |
| A pause | Does not clear the gate. It holds the breach total still while theta is below the floor. |

## When the gate reads true

`terminationPending()` reads `true` while any live currency:

1. has a Guardian co-sign less than seven days old;
2. has theta below its floor (`thetaMinOf`); or
3. has a net breach total of at least half the grace window.

The breach total counts only time below the floor that is not paused. The gate reopens when no live currency meets any of the three cases.

## The alert

Start a governance termination review when either case holds:

1. The gate has read `true` for longer than two grace windows, with no Guardian co-sign in force. The grace window is `grace_window` in the `[termination]` block of `config.toml`. It is 604800 seconds (7 days) at `629eecb`, so two windows are 14 days. The contract stores the window with no getter, so read the value the deployment used.
2. Redeemers report an eligible epoch that `fulfillEpoch` refuses. Check with `cast call <VifiUSDC> "fulfillEpoch()"`. A revert with `Vault__TerminationPending`, while `terminationPending()` reads `true`, means the gate is the cause. If `cast` prints only hex, compare it with `cast sig "Vault__TerminationPending()"`.

## Steps

1. Read the gate: `cast call <MetaVifi> "terminationPending()(bool)"`.
2. For each live currency, read `cosignedAtOf` as [read-core-state](read-core-state.md) says, then `theta(bytes32)(uint256)` and `thetaMinOf(bytes32)(uint256)`. The ids are in `currencyIds(uint256)`. Skip a currency whose `currency(bytes32)` shows `terminated` as true.
3. Note the first time the gate read `true` with no co-sign in force. Poll at least daily. This count is wall-clock time, so a pause inside the stretch adds to it without adding to the breach total.
4. When a case in The alert holds, tell the Curator and the Guardian. Give the currency id, the readings, the times and the epoch check.
5. To terminate, follow [Terminate a currency](terminate-a-currency.md): the Guardian pauses the currency, and only then co-signs with `cosignTermination(bytes32)`. The co-sign is valid for seven days, and a new co-sign restarts that window.
6. The Curator then calls `declareTermination(bytes32)` on `VifiKeeper` within those seven days, while the pause still stands. The Curator's execution delay does not apply. A termination is final. The Guardian releases the pause after it.
7. Do not rely on `enforceTermination`. It terminates a currency only when the breach total reaches one whole grace window. A cycle that keeps each dip under one window never triggers it.

**Confirm:** after a termination, `terminationPending()` no longer counts that currency. A terminated currency does not hold the gate. The gate can still read `true` because another live currency holds it.
