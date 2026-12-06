# Respond to a Uniswap protocol fee on a vpAMM

**For:** proposers, the engineers who watch the protocol and build the Safes' transactions.
**You need:** an RPC URL for the network, `cast`, the currency's id, and the [deployment record](../../../deployments/) for the PoolManager and the currency's vpAMM key.
**Checked against:** the branch that adds the refusal (protocol issue #285), before its release tag.

Uniswap's PoolManager can charge a protocol fee on any pool. A fee on a currency's vpAMM takes a share of each swap's input out of the pool, so the vpAMM hook refuses every swap on that pool while the fee is set. The currency's `expansion` and `contraction` revert with `vpAMM__ProtocolFeeSet(protocolFee)` until the fee is zero again. ViFi holds no role that can set or clear a protocol fee. The fee controller does.

## Quick reference

| | |
|---|---|
| Symptom | `expansion` or `contraction` on one currency reverts. The PoolManager wraps the error in `WrappedError(hook, beforeSwap, reason, HookCallFailed)`, and a trade through the VARQ pool wraps it a second time. The innermost reason is `vpAMM__ProtocolFeeSet(uint24 protocolFee)`. |
| `protocolFee` | Two 12-bit fees in one `uint24`, in pips (1 pip is 0.0001%), each at most 1000. The low 12 bits price a swap of the pool's currency0 for currency1, the high 12 bits the other way. Any nonzero value stops the pool in both directions. |
| Who sets it | The PoolManager's protocol fee controller writes it. The PoolManager's owner picks the controller, and the controller's fee setter or policy prices each key. On Base the controller exposes `triggerFeeUpdate(PoolKey)`, which anyone can call once its policy gives a nonzero answer for the key. |
| Who ends it | The controller's fee setter, or its policy, or the PoolManager's owner. Not ViFi. On Base all of them are one address, `0x31FAfd4889FA1269F7a13A66eE0fB458f27D72A9` [T: `cast call`, 2026-12-06]. The stop lasts as long as the fee stays set. |
| Still works | An OTC request the desk fills whole, `addDepth`, `removeDepth`, `realizeForLoss`, termination and `claimFiat`, the vault and the ssAMM. |
| Stopped | `expansion` and `contraction` of the affected currency, directly or through the VARQ pool, and any OTC request whose remainder needs the vpAMM. |

## Step 0: Check before it bites

Run these on a schedule and after the hook and the pools are deployed. Every result must be 0.

1. The policy's family for the real hook: `cast call <policy> "hookFamilyId(address)(uint8)" <vpAMMHook>`. Read `<policy>` with `cast call <controller> "policy()(address)"`.
2. The controller's answer for each live vpAMM key: `cast call <controller> "getFee((address,address,uint24,int24,address))(uint24)" "(<currency0>,<currency1>,<fee>,<tickSpacing>,<vpAMMHook>)"`.
3. Each vpAMM pool's own protocol fee, with the slot read in Step 1.

A nonzero family or `getFee` means a fee is one `triggerFeeUpdate` call away from stopping that VARQ. All currencies share one vpAMM hook, so a family set on it reaches every currency.

## Step 1: Confirm the fee is set on the vpAMM

1. Take the pool id of the currency's vpAMM key: `cast keccak $(cast abi-encode "f(address,address,uint24,int24,address)" <currency0> <currency1> <fee> <tickSpacing> <hooks>)`.
2. Find the pool's state slot: `cast index bytes32 <poolId> 6`. Slot 6 is the PoolManager's `_pools` mapping.
3. Read it: `cast call <PoolManager> "extsload(bytes32)(bytes32)" <slot>`.
4. Shift the value right by 184 bits and mask 24 bits. That is the packed `protocolFee`. A nonzero result confirms the cause.

## Step 2: Find who set it

1. Read the controller the PoolManager names: `cast call <PoolManager> "protocolFeeController()(address)"`.
2. Ask what the controller says for the key: `cast call <controller> "getFee((address,address,uint24,int24,address))(uint24)" "(<currency0>,<currency1>,<fee>,<tickSpacing>,<hooks>)"`.
3. Read the override for the pool: `cast call <controller> "poolOverrides(bytes32)(uint24)" <poolId>`. A result of 0 means no override. The controller also has `ZERO_FEE_SENTINEL()`, which reads 16777215; its name suggests an explicit zero override is stored as that value, but the policy source is not verified, so check how it is used before relying on it.
4. Read what explains a policy fee on the hook: `cast call <controller> "policy()(address)"`, then on the policy `isHookedNativeMathFeeOn()(bool)` for the global switch and `hookFamilyId(address)(uint8)` for the real vpAMM hook. A family id above 0 gives the hook the policy's default fee for that family (`familyDefaults(uint8)(uint24)`); this comes from the policy's function names and a fork probe, because its source is not verified. A fee can also come from a token-pair rule (`setPairClassFee`), which has no simple read here: if the switch, the family and the override all read zero and `getFee` is still nonzero, ask the fee setter.
5. Read the PoolManager's `ProtocolFeeUpdated(poolId, protocolFee)` and `ProtocolFeeControllerUpdated(controller)` events to see when and by which controller the fee was written.

## Step 3: Get the fee cleared

1. Ask the controller's fee setter to clear the pool's override, or its owner to change the policy, so that `getFee` returns 0 for the key. If the PoolManager's owner installed a new controller, ask that owner.
2. Call `triggerFeeUpdate(key)` on the controller. Anyone can. Until it runs, the pool keeps the old fee even when the policy already answers 0.
3. Do not look for a ViFi call that clears it. No ViFi door sets a protocol fee, and the hook refuses the swaps that would carry one.

## Step 4: While the fee is set

1. Tell integrators that `expansion` and `contraction` of the currency are stopped and why. Their calls revert and no funds move.
2. Nothing accrues from the vpAMM while its swaps are refused, so no wind-down step is needed. Do not read `protocolFeesAccrued(FT)` or `protocolFeesAccrued(RT)` as a signal: the PoolManager keeps that ledger per token across every pool, and an outsider's FT pool can make it nonzero. The signal is the vpAMM pool's own `slot0` protocol fee (Step 1). Holders keep their FT and can still claim at a termination.
3. Do not use the Guardian pause as a response. It stops `claimFiat` and the ssAMM, which keep working.
4. The stop lasts as long as the fee stays set, and only the fee setter can clear it. If it is not cleared, ViFi's only lever is termination of the currency: the Guardian co-signs and the Curator declares it, one currency per transaction, and holders are then paid through `claimFiat`. The owner decides whether to set a time limit for that step.

## Step 5: Confirm it ended

1. Repeat Step 1: the packed `protocolFee` reads 0.
2. Call `expansion` for a small amount through a router or `cast call` in a simulation. It succeeds, and so does a small `contraction`.
