# MetaVifi bytecode reduction

Baseline: `c44f14b`, Solidity 0.8.30, Foundry 1.5.1, `optimizer_runs = 200`, `via_ir = true`, Cancun.

## Runtime size

| Contract | Before (bytes) | After (bytes) | Change |
| --- | ---: | ---: | ---: |
| MetaVifi | 24,779 | 23,928 | -851 |
| AirlockLib | 9,712 | 10,958 | +1,246 |

MetaVifi has 648 bytes of margin below the 24,576-byte EIP-170 limit.
`test/MetaVifi.t.sol` checks the deployed runtime size and records `snapshots/MetaVifiTest.json`.

## Change

`AirlockLib` now implements the shared P1/P7 mint leg and its funding-factor calculation.
The core retains its existing ABI and storage layout. Its internal helpers forward to the linked library.
The library checks the pre-mint purse before it changes the escrow, parked books, and token supplies.
`EPSILON` has one definition in the library; the core's test-facing constant refers to it.

The deployment already links `AirlockLib`. This change needs no new library dependency.

## Gas cost

These medians come from `ExpansionTest` and `DepthTest`, with `--isolate --gas-report` and the same pinned fork.
The comparison uses six expansion calls and twelve addDepth calls on each version.

| Path | Before | After | Change |
| --- | ---: | ---: | ---: |
| MetaVifi.expansion | 284,120 | 287,371 | +3,251 |
| MetaVifiHarness.addDepth | 262,593 | 263,364 | +771 |

Each mint path adds a delegatecall. `addDepth` already calls AirlockLib, so the library is warm for its second call.
The public `lambda` quote also delegates to AirlockLib.

## Verification commands

```sh
forge build src/MetaVifi.sol --offline --sizes
forge test --isolate --offline -j 2
forge coverage --no-match-test '[bB]ytecodeSize' --report lcov --report summary --isolate --offline -j 2
```

The coverage command excludes the size test because coverage produces unoptimized runtime code.
The optimized test run checks the size limit independently.
