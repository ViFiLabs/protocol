# Cyfrin audit remediation

Review baseline `47de00c`.

| Finding | Outcome | Fix commit | Regression |
|---|---|---|---|
| [Cyfrin #2](https://github.com/Cyfrin/audit-2026-10-vifi/issues/2) / [ViFi #393](https://github.com/ViFiLabs/protocol/issues/393) | Fixed. VARQ expansions and depth additions return to par at the oracle crossing or when the subsidy reaches available headroom. Exact-output sizing uses the same funding curve. | This commit (`fix(vpamm): stop the funding subsidy at the equilibrium crossing`) | [LambdaTest](../../test/Lambda.t.sol) (`test_expansion_stopsAtTheOracleCrossingWhenSubsidized` and `test_expansion_stopsAtTheOracleCrossingWhenThrottled`). |

## ViFi #393 verification

- Both expansion regressions failed on `47de00c` and passed with the fix. A depth-addition regression confirms that hub-funded issuance uses the same crossing.
- Foundry 1.8.7 passed 62 focused tests. The stateful expansion campaign ran 640 calls with zero handler reverts. Exact-output tests check agreement with exact-input settlement at 0 and 20 bps, plus an expansion with a partial OTC fill.
- The Python bisection tests cover both funding directions. The MSML comparison at `835fe7f` reached both crossings and the headroom limit over 2,000 cases, with a worst relative expansion error of `4.754e-16`.
- PR-profile gas snapshots were refreshed for the Universal Router and contraction benchmarks. Routed expansion used 161 fewer gas units for exact input and 34 fewer for exact output.
- `MetaVifi` runtime grew from 24,537 to 24,739 bytes (+202), 163 bytes above EIP-170. `MetaVifiHarness` grew by 200 bytes and `VARQLib` grew by 329 bytes. Runtime size recovery is tracked by the fix plan after PR #379 is rebased.
