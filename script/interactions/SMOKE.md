# Post-deployment smoke test

One small trade each way through the chain's stock Universal Router, after a currency's book is seeded. It proves that the VARQ pool, the vpAMM and the ssAMM are wired for that currency, end to end. The deployment runbook is [`script/README.md`](../README.md). Its [integrator notes](../README.md#integrator-notes) hold the settle-first rule this page uses.

There is no ViFi router. A trade is a two-hop v4 path in one unlock, and any v4 router can walk it:

- USDC to fiat: the VARQ pool (`MetaVifi.currency(id).varqKey`, USDC to FT), then the ssAMM (`ssammKey`, FT to rwaFiat).
- Fiat to USDC: the reverse.

No script runs this test. Every step is a `cast` call or send, or one router call that the operator builds. `test/UniversalRouter.t.sol` has the exact encoding, including the four-field `ExactInputParams` struct that the router deployed on Base decodes.

## Addresses

| Contract | Base mainnet (8453) | Base Sepolia (84532) |
|---|---|---|
| Universal Router | `Addresses.UNIVERSAL_ROUTER` `0x6fF5693b99212Da76ad316178A184AB56D299b43` | unknown, set before the run |
| `V4Quoter` | `Addresses.V4_QUOTER` `0x0d5e0F971ED27FBfF6c2837bf31316121532048D` | unknown, set before the run |
| Permit2 | `Addresses.PERMIT2` `0x000000000022D473030F116dDEE9F6B43aC78BA3` | `Addresses.PERMIT2` `0x000000000022D473030F116dDEE9F6B43aC78BA3` |
| PoolManager | `Addresses.POOL_MANAGER` `0x498581fF718922c3f8e6A244956aF099B2652b2b` | `Addresses.POOL_MANAGER_BASE_SEPOLIA` `0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408` |

A router or quoter that is not the one named here is the operator's to supply and to check: its `poolManager()` must return the chain's PoolManager. The Base Sepolia router may decode another `ExactInputParams` shape than the one in the test. That is unknown too: read the router's source before the run.

## Rules for the trade

1. Approve Permit2 for USDC and for the rwaFiat. Then call `Permit2.approve(token, UniversalRouter, amount, expiry)` for each.
2. Quote with the chain's `V4Quoter.quoteExactInput` over the same path, off-chain, before you sign. Set `amountOutMinimum` to that quote less a slippage limit you set first.
3. Never quote inside the trading transaction. A quote read from a pool that someone moved earlier in the block approves its own price.
4. Never derive the minimum from the oracle rate. A buy pays the mint at the oracle rate plus a vpAMM leg at spot. A sell pays at the supply ratio plus the vpAMM price. So an oracle-rate bound does not protect a buy and can revert an honest sell.
5. Send `UniversalRouter.execute` with one `V4_SWAP` command (`0x10`) whose actions are `[SETTLE, SWAP_EXACT_IN, TAKE_ALL]`. The swap-first order `[SWAP_EXACT_IN, SETTLE_ALL, TAKE_ALL]` is not safe for a USDC buy or for a direct vFiat sale. Settle first in both directions here.

Exact-out works the same way, with `V4Quoter.quoteExactOutput` and `SWAP_EXACT_OUT`. Set `amountInMaximum` to the pre-trade quote plus your slippage limit, never from the oracle rate. The output is exact and the input is rounded up, at most a few raw units over the least. A USDC buy settles `amountInMaximum` first, then takes back the unused USDC. The [integrator notes](../README.md#integrator-notes) give the action lists.

## The round trip

`<id>` is `cast keccak "<CODE>"` for the currency's code, such as `NGN`. `<trader>` is an account that is not a protocol role. Read each balance with `cast call <token> "balanceOf(address)(uint256)" <account> --rpc-url <RPC>`.

| # | Step | Recipe or command | Expected result |
|---|---|---|---|
| 1 | Check that the currency is admitted | `cast call <MetaVifi> "navLP(bytes32)(uint256)" <id>` | A non-zero value. |
| 2 | Read the pool keys | Read `MetaVifi.currency(id)` and take `ft`, `varqKey` and `ssammKey`. | The three values are non-zero. |
| 3 | Check the router and the quoter | `cast call <router> "poolManager()(address)"` and the same on `<quoter>` | Both return the chain's PoolManager. |
| 4 | Fund the trader | On Base Sepolia, `cast send <MockUSDC> "mint(address,uint256)" <trader> <amount>` (the mock's mint is open). Send the trader ETH for gas. | The trader holds the USDC for the forward leg. |
| 5 | Approve Permit2 | `cast send <USDC> "approve(address,uint256)" <Permit2> <amount>`, the same for `<rwaFiat>`, then `cast send <Permit2> "approve(address,address,uint160,uint48)" <token> <router> <amount> <expiry>` for each token | Each allowance reads back through `Permit2.allowance`. |
| 6 | Quote USDC to fiat | `cast call <quoter> "quoteExactInput(...)"` over the path `[VARQ pool to FT, ssAMM to rwaFiat]` with `exactCurrency` USDC | A non-zero amount of rwaFiat. The quoter reverts when the PoolManager holds less USDC than the input: see the integrator notes for the settle-first quote. |
| 7 | Read the balances before the forward trade | `balanceOf` of the trader and of the core, and of the Universal Router, both hooks, `VifiKeeper`, the vpAMM door and `ViFiFactory`, each for USDC, rwaFiat and FT; and `currency(id).sU` | Recorded. |
| 8 | Trade USDC to fiat | `UniversalRouter.execute(0x10, [abi.encode(actions, params)], deadline)` with the actions `[SETTLE, SWAP_EXACT_IN, TAKE_ALL]`, `amountOutMinimum` set from step 6 | The call succeeds. The trader's USDC falls by exactly the input. The trader's rwaFiat rises by at least the minimum. |
| 9 | Check the books | The same reads as step 7 | The core's USDC rises by exactly the input. The router and every other bystander hold what they held before. Record `sU` before and after. |
| 10 | Quote fiat to USDC | `cast call <quoter> "quoteExactInput(...)"` over the path `[ssAMM to FT, VARQ pool to USDC]` with `exactCurrency` the rwaFiat, for the rwaFiat the trader now holds | A non-zero amount of USDC. |
| 11 | Trade fiat to USDC | The same `execute` call with the actions `[SETTLE, SWAP_EXACT_IN, TAKE_ALL]`, `currencyIn` the rwaFiat and `amountOutMinimum` set from step 10 | The call succeeds. The trader's rwaFiat falls by exactly the input. The trader's USDC rises by at least the minimum. |
| 12 | Check the books again | The same reads as step 7 | The core's USDC falls by what the trader received. Every bystander holds what it held before. |
| 13 | Record the round trip | Add a row to the round-trip table of `deployments/<chainId>.md`: the chain, the currency, both transaction hashes, both amounts in and out, the quotes, and the USDC the trader lost on the round trip | The trader holds less USDC than it started with. The loss is the fees and the spread, and no figure for it is set here. |

If a step does not give the expected result, stop and read [Deploy and admission refusals](../../docs/runbooks/operators/deploy-refusals.md) and the revert. Do not raise a slippage limit to make a trade pass.

## What this does not test

- An exact-out trade. The steps above are exact-in only.
- A trade of any size beyond a small test amount.
- The oracle. The trade uses the rate the gate serves. A real Reclaim proof publish is a separate step.
