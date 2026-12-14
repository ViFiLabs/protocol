# Check a Uniswap protocol fee on a vpAMM (monitor only)

**For:** proposers, the engineers who watch the protocol.
**You need:** an RPC URL for the network, `cast`, and the [deployment record](../../../deployments/) for the PoolManager and the currency's vpAMM key.
**Checked against:** the branch that moves the vpAMM into its hook ledger (protocol issue #510), before its release tag.

Uniswap's PoolManager can charge a protocol fee on any pool. A fee on a currency's vpAMM has no effect on ViFi. The vpAMM hook takes the whole amount of every swap through the delta it returns, so the PoolManager swaps nothing and charges no protocol fee. The core's `expansion` and `contraction` keep working, nothing accrues to `protocolFeesAccrued` for the vpAMM's tokens, and no token leaves custody. ViFi holds no role that can set or clear a protocol fee, and none is needed. There is nothing to respond to. This runbook only says how to see the fee, for the record, and what to do if the assumption ever breaks.

## Quick reference

| | |
|---|---|
| Symptom | None. Swaps on the vpAMM succeed whatever the fee. |
| `protocolFee` | Two 12-bit fees in one `uint24`, in pips (1 pip is 0.0001%), each at most 1000. The low 12 bits price a swap of the pool's currency0 for currency1, the high 12 bits the other way. |
| Who sets it | The PoolManager's protocol fee controller writes it. The PoolManager's owner picks the controller, and the controller's fee setter or policy prices each key. On Base the controller exposes `triggerFeeUpdate(PoolKey)`, which anyone can call once its policy gives a nonzero answer for the key. On Base one address, `0x31FAfd4889FA1269F7a13A66eE0fB458f27D72A9`, owns the PoolManager, the controller and the policy and is the fee setter [T: `cast call`, 2026-12-06]. |
| Action | None while the check below holds. |
| Pinned by | `test/vpAMMProtocolFee.t.sol`: with a fee set on the vpAMM key, or on the VARQ and ssAMM keys too, every core operation and composed route succeeds and the PoolManager's accrued fees for USDC, the fiat token, the redemption token and rwaFiat do not move. |

## Step 1: Read the fee set on the vpAMM

1. Take the pool id of the currency's vpAMM key: `cast keccak $(cast abi-encode "f(address,address,uint24,int24,address)" <currency0> <currency1> <fee> <tickSpacing> <hooks>)`.
2. Find the pool's state slot: `cast index bytes32 <poolId> 6`. Slot 6 is the PoolManager's `_pools` mapping.
3. Read it: `cast call <PoolManager> "extsload(bytes32)(bytes32)" <slot>`.
4. Shift the value right by 184 bits and mask 24 bits. That is the packed `protocolFee`. A nonzero result means a fee is set. It changes nothing for the vpAMM.

## Step 2: Check that nothing accrues

1. Before a core swap on the currency (a small `expansion`, in a simulation or in the usual flow), read `protocolFeesAccrued(<FT>)` and `protocolFeesAccrued(<RT>)` on the PoolManager.
2. Read them again after it. Both must be unchanged. The PoolManager keeps that ledger per token across every pool, so compare before and after one swap, not the absolute value: an outsider's pool on the same FT can make FT nonzero.

## Step 3: If a ledger moves

A rise in `protocolFeesAccrued` for a vpAMM token, caused by a core swap, would mean the hook's assumption broke. Tell the Owner at once and stop proposing depth moves on that currency until the cause is known. Do not use the Guardian pause as the response: it stops `claimFiat` and the ssAMM, which keep working.
