# POC: renting the protocol

> Design spec for the rented-infrastructure POC, built on branch `poc/external-infra`.
> Milestone 1 is delivered; milestone 2 is not started. Nothing is deployed anywhere —
> the whole thing lives as fork tests against pinned Base mainnet.

## Thesis

Every leg of ViFi that an already-deployed protocol can perform should be
performed by that protocol, not by code we write and audit. What survives that
subtraction is the protocol's irreducible core. This POC measures what survives.

The number to beat is `vifi-v4-hooks`, which implements the same protocol on
deployed Uniswap v4 in **5,820 LoC** of first-party Solidity. At the end of
milestone 1 this design's owned surface **measures 618 lines, 346 of them code**
(see "What we own"). The comparison is only as sound as the counting rule on the
other side of it, which is not ours; what is not in doubt is the omission the
comparison flatters, recorded under "Prior art".

## Decisions

| # | Decision | Rationale |
|---|---|---|
| D1 | Clean room: this branch **deletes** the parent protocol; `src/` holds only POC code | Structural, not enforced. The v1 contracts, tests, scripts, snapshots and broadcast artifacts are removed on `poc/external-infra` and remain on `main`. Nothing can import code that is not in the tree, so no gate is needed — an earlier draft spent three subagent dispatches hardening one before this was seen |
| D2 | Success bar: deposit → SPLIT → swap both legs → RECOMBINE → vault redeem, with idle USDC earning and marking into NAV | Guarantor lifecycle deferred |
| D3 | Fork tests only, against Base mainnet | Every counterparty real, fully reproducible, nothing left standing to operate |
| D4 | vpAMM = vanilla full-range Uniswap v4 pool (RT/FT), no hook | Confirmed by `vifi-v4-hooks`: a vanilla pool suffices for this leg |
| D5 | ssAMM = Curve stableswap-ng pool (FT/cNGN) | Chosen over Aerodrome on evidence — see below |
| D6 | The USDC vault is a Yearn v3 vault from the permissionless factory | Yearn owns share math, withdrawal queues, roles, and the debt allocator |
| D7 | One yield strategy: sUSDS via Sky PSM3 | sUSDe rejected on evidence — see below |
| D8 | `O_R` = CBN rate, sourced from the Chainlink NGN/USD feed | Chainlink tracks the CBN NFEM window to 0.005% — see below |
| D9 | Pool liquidity is sourced from the core's float `A_U`, not from the harness | Canon: `Valuations.nav` is `s.aU` plus every VFE's booked `NAV_LP`, so the **core** holds the positions and the vault holds a claim on `nav()`. Supersedes the earlier harness-seeded scoping |
| D10 | The G-book **is** the Curve LP token: `S_G` ≡ LP balance, no vault | A Curve NG pool is its own ERC-20, so custody, claims, NAV and balanced unwind are native to the token. The G-book reaches **zero owned lines**; a vault on top would add a dependency and remove no code. D9 still holds for the vpAMM leg |
| D11 | `putFloat`/`drawFloat` is a Yearn TokenizedStrategy | The strategy interface is the float pair verbatim: `_deployFunds` → `putFloat`, `_freeFunds` → `drawFloat`, `_harvestAndReport` → the claim on `nav()`. One vault, two strategies; Yearn's debt allocator decides float versus yield and `update_max_debt_for_strategy` caps each |
| D12 | Genesis ships first; the round trip is milestone 2 | Genesis is the deploy-script-heavy half, which is where this design claims the wiring lives |

## What we rent

Every address below was probed on Base mainnet on 2026-09-01. Evidence is the
contract's own answer, not documentation.

| Role | Address | Verified by |
|---|---|---|
| USDC | `0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913` | `symbol()="USDC"`, `decimals()=6` |
| cNGN | `0x46C85152bFe9f96829aA94755D9f915F9B10EF5F` | `symbol()="cNGN"`, `decimals()=6` |
| USDS | `0x820C137fa70C8691f0e44Dc420a5e53c168921Dc` | `symbol()="USDS"` |
| sUSDS | `0x5875eEE11Cf8398102FdAd704C9E96607675467a` | `symbol()="sUSDS"`, `decimals()=18` |
| Sky PSM3 | `0x1601843c5E9bC251A3272907010AFa41Fa18347E` | `usdc()`, `usds()`, `susds()` return the three rows above; `totalAssets()=3.528e24` |
| v4 PoolManager | `0x498581fF718922c3f8e6A244956aF099B2652b2b` | 24,010 bytes; `owner()=0x31FAfd48…` |
| Curve NG factory | `0xd2002373543Ce3527023C75e7518C274A51ce712` | `pool_count()=728`; `pool_list(0)` → USDC/USDM pool with `A()=1500`, `fee()=1e6` |
| Curve pool = its own LP token | (the pool address) | sample pool answers `symbol()="usdc-usdm"`, `decimals()=18`, `totalSupply()=1.359e21`, `get_virtual_price()=1.0401e18` |
| Yearn v3.0.4 factory | `0x770D0d1Fb036483Ed4AbB6d53c1C88fb277D812F` | `name()="Yearn v3.0.4 Vault Factory"`, `apiVersion()="3.0.4"` |
| Chainlink NGN/USD | `0xdfbb5Cbc88E382de007bfe6CE99C388176ED80aD` | `description()="NGN / USD"`, `decimals()=8`, `aggregator()=0x74535Ecc…` |

Vendor interfaces are submoduled wherever the vendor ships Solidity, rather than
hand-written: `yearn/tokenized-strategy` (`BaseStrategy`, which the float strategy
implements), `sparkdotfi/spark-psm` (`IPSM3`), `chainlink-brownie-contracts`
(`AggregatorV3Interface`). The reason is that a hand-written header can compile and still
mean something else — `swapExactIn(assetIn, assetOut, …)` with the first two transposed
swaps the wrong way — and on a surface we *implement* rather than call, a mismatch is
silent. The exceptions are the two Vyper vendors — Curve's pool and factory, and Yearn's
*vault* and factory (Yearn's *strategy* side is Solidity and is submoduled) — which ship no
Solidity header to import.

### Why Curve rather than Aerodrome (D5)

| | Aerodrome `0x420DD381…` | Curve NG `0xd2002373…` |
|---|---|---|
| pools | 28,710 | 728 |
| fee | `stableFee()=5` → 0.05%, set by governance | per-pool at deploy; a live pool runs 1 bps (`fee()=1e6` of `1e10`) |
| `A` | not a parameter (fixed `x³y+y³x`) | chosen at deploy (`A()=1500` → A=15 on the sample pool) |

ViFi's ssAMM parameterises `A` at registration. Curve is the only one of the two
that lets us set it, and its fee floor is an order of magnitude lower.

### Why sUSDS and not sUSDe (D7)

sUSDS is reachable from USDC through PSM3 at par with no slippage, and prices as
a redeemable ERC-4626. sUSDe **on Base is not ERC-4626**: `asset()`,
`totalAssets()` and `convertToAssets()` all revert on
`0x211Cc4DD073734dA055fbF44a2b4667d5E5fE5d2`; only `decimals()` answers. Staking
happens on Ethereum, so a Base-side strategy could only acquire it by swapping at
a market price with no redemption path — making its mark a manipulable DEX price
rather than a redeemable NAV. ViFi's AYC design requires the opposite.

### Why Chainlink carries a central-bank rate (D8)

`O_R` is the CBN rate. Measured 2026-09-01 against the feeder's own source
(`cbn.gov.ng/api/GetAllNFEM_RatesGRAPH`, field `weightedAvgRate`):

```
CBN NFEM  Sep-01-2026 : 1,329.43
CBN NFEM  Aug-31-2026 : 1,332.94
Chainlink (8 min old) : 1,333.01     0.005% from the Aug-31 print
```

Since the 2023 float the CBN's published rate *is* the market-determined NFEM
weighted average, so the two series coincide. Two caveats stand: Chainlink
appears to lag the CBN print by roughly a day, which matters to an exit floor of
`min(recorded, TWAP)`; and only `OracleZk` proves the CBN print itself, so it
remains the production answer if the windows ever diverge as they did pre-2023.

## What we own

Counted at the end of milestone 1 with `find src -name '*.sol'`; **raw** is every
line, **code** drops comment and blank lines. Both are given because neither is
self-evidently the right one and only one of them is comparable to a number
someone else counted.

| Contract | Purpose | raw / code |
|---|---|---|
| `FT.sol`, `RT.sol` | ERC-20s, mint/burn gated to the core | 60 / 38 |
| `Core.sol` | `split` against `O_R`; holds the float `A_U`; custodies both LP positions; books `NAV_LP`; exposes `nav() = A_U + Σ NAV_LP`, `putFloat`, `drawFloat`, `maxDraw`, the deployer-gated pool openers, and a one-time `setFloatStrategy` binding that gates the float pair. `recombine` is milestone 2 | 349 / 201 |
| `CoreFloatStrategy.sol` | Yearn `BaseStrategy`: `_deployFunds` → `putFloat`, `_freeFunds` → `drawFloat`, `_harvestAndReport` → `nav()` plus any idle asset, and `availableWithdrawLimit` → `core.maxDraw()` plus idle. **Not** `maxWithdraw`, which is `external` on the TokenizedStrategy singleton and cannot be overridden | 52 / 22 |
| `ChainlinkRateSource.sol` | `O_R` behind the one-function `IRateSource`, so the source swaps for `OracleZk` without touching the core | 30 / 19 |
| `Addresses.sol` | the rented addresses, each with the answer that identified it | 29 / 14 |
| ~~`SUSDSStrategy.sol`~~ | Deferred to milestone 2 — genesis needs no yield leg | — |
| `interfaces/` | Hand-written for the **Vyper** vendors only — Curve's pool and factory, Yearn's vault and factory. Neither ships a Solidity header to import, and every other vendor surface is submoduled. Each carries only the members a test actually calls, and their signatures are pinned by fork assertions, the same tripwire the addresses get | 98 / 52 |
| **Total** | | **618 / 346** |

The pre-genesis draft estimated ~600 and the measurement came in at 618 raw, so
the estimate held. It held for a reason worth stating: taking D9 and D11 moved
float custody, position custody and `nav()` in-house, which is where canon puts
them, and `Core.sol` is 56% of the owned surface as a result.

## Milestone 1 — genesis (delivered)

The first deliverable. One fork test, mostly deploy-script wiring:

1. Deploy `FT` (vNGN), `RT`, `Core`; register NGN with its parameters; bind `O_R` to the Chainlink aggregator
2. `deploy_new_vault(USDC, …)` on the Yearn factory; deploy `CoreFloatStrategy`; `core.setFloatStrategy(address(strategy))`; `set_role` and `set_deposit_limit` (the factory records a role manager but grants it nothing, and a fresh v3 vault caps deposits at zero, so neither is optional either); `add_strategy`; `update_max_debt_for_strategy` sets the float cap. **The bind is not optional** — `putFloat`/`drawFloat` are gated on it, so without it step 4 reverts `NotFloatStrategy`. It must be called by the address that deployed the core, which is recorded immutably at construction. The vault carries **one** strategy in M1 — `SUSDSStrategy` and the AYC cap belong to milestone 2, where yield is actually exercised
3. LPs deposit USDC into the vault and receive shares
4. `update_debt(CoreFloatStrategy, x)` → `putFloat(x)` → the core's `A_U = x`
5. The core splits from `A_U` at `O_R`; `PoolManager.initialize` the RT/FT pool at `P_R = O_R`; mint the full-range position, owned by the core
6. `deploy_plain_pool([FT, cNGN], A, fee)`; the **Issuer** seeds it 1:1 as first Guarantor, so `S_G > 0` from birth (protocol#50, §7.1.1)
7. Assert the genesis invariants: `P_R = O_R`, `S_G > 0` (as the Issuer's LP *balance*, not
   `add_liquidity`'s return), `nav()` conserved against the USDC that entered the float, and
   the opening ratio per CM §5.8 — checked as **value parity between the pool's own custodied
   balances**, cNGN scaled by `1e12`.

   Not `get_virtual_price() ≈ 1e18`: that **cannot fail on a first deposit**. Curve NG mints
   `mint_amount = D` when `total_supply == 0`, so `get_virtual_price() = D·1e18/totalSupply`
   is `1e18` identically for any opening ratio — confirmed empirically against a 3x-lopsided
   seed. The `1e12` scaling reproduces Curve's own internal `rate_multiplier`
   (`10^(36-decimals)`), so the parity check is mechanism-identical rather than a heuristic.

**The adversarial test that belongs here**, because it is the sharpest new risk
in D11: Yearn's debt allocator may call `_freeFunds` on any rebalance, which is
`drawFloat`. Assert that an allocator withdrawal exceeding `core.maxDraw()` is
refused — that the vault cannot break a core solvency constraint while behaving
correctly by its own rules.

### Result

`test_genesis_endToEnd` in `test/Genesis.t.sol` runs all seven steps in one fork test.
The suite is **55 tests across 8 files**, every one of them a fork test at
`Addresses.FORK_BLOCK`; `make poc-test` runs it. The four invariants, observed:

| | Invariant | Observed at the pinned block |
|---|---|---|
| I | `P_R = O_R` | `rho() = 1333013410114905755950` against `oR() = 1333013410114905755951`, both WAD — one wei apart |
| II | `S_G > 0` from birth | `26660268202298057559510000`, held by the Issuer as an LP balance |
| III | nav conserved | `nav() = 99999999999` against the `100000000000` that entered the float: `A_U = 50000000000` plus `NAV_LP = 49999999999` |
| IV | opening ratio, CM §5.8 | FT `13330134101149057559510000` against cNGN·1e12 `13330134101149000000000000` — 5.76e10 apart, inside the 1e12 granularity of cNGN's last digit |

Each was checked by mutation rather than by reasoning, because two of the four
originally could not fail at all and reasoning is what let them through:

| Mutation | Fails |
|---|---|
| `_sqrtPriceX96FromOr` opens the pool at `2·O_R` | I, `2666026820229811511901 !~= 1333013410114905755951` |
| `_issuerSeed` seeds a third of the cNGN leg | IV, off by `8.9e24` |
| the Issuer never calls `add_liquidity` | II, `0 <= 0` |
| `seedVpamm` stops decrementing `aU` | III, `149999999999` |
| `navLP()` returns `0` | III, `50000000000` |
| `navLP()` reverts to the superseded par-sum mark | III, `149999999999` — the 2x this design already rejected once |
| `putFloat` books `A_U` without pulling the USDC | the custody readback in step 4, `0 != 100000000000` |
| `setFloatStrategy` is not called | step 4 reverts `NotFloatStrategy`, which is the claim above stated as a test |
| the pool is opened upside down (**both** the `_sqrtPriceX96FromOr` branch and `rho()`'s) | III, `75000014069` — **not** I, which survives it exactly. An inverted price strands a leg at mint, so conservation catches what the price equality cannot |

That last row is why invariant I is not the vpAMM's real check. The direct
rejections of an inverted pool are `test_genesis_vpammOpensAtPrEqualsOr`'s
off-chain-derived sqrt price and its tick sign, and both orderings are exercised:
which one the fixture's core takes is a function of the test contract's deployment
nonces, and it flipped from RT-first to FT-first the moment `setUp` gained the
TokenizedStrategy stand-up, so the paired test now searches for whichever ordering
the fixture did *not* land on.

**What genesis established.** A rented Yearn v3 vault reaches the core's float
without the core giving up custody: `deploy_new_vault` → `set_role` →
`set_deposit_limit` → `add_strategy` → `update_max_debt_for_strategy` → an LP
`deposit` → `update_debt` → `putFloat` → `A_U`, driven end to end rather than
short-circuited by calling the strategy directly. The core custodies the v4
position and books `NAV_LP` off the PoolManager's own ledger (D9). The G-book is
the Curve LP token and cost zero owned lines (D10). And the vault cannot pull float
the core has committed — `availableWithdrawLimit` refuses it before `_freeFunds`
is reached (`test_allocatorCannotDrawCommittedFloat`).

**What genesis did not establish.** Nothing round-trips: no swap on either leg, no
`recombine`, no redeem, no yield — that is D2's success bar and it is milestone 2
entire. `SUSDSStrategy` is not written and the vault carries one strategy, so the
allocator never chooses between float and yield. `A` is unmeasured. The exit floor,
the async epoch semantics, the cooldown τ, the L-book limit policy and `OracleZk`
are all still absent, exactly as "What this does not prove" says.

## Milestone 2 — the round trip

One fork test is the spec:

1. Start from the milestone-1 genesis state: both pools live, `A_U` funded, `S_G > 0`
2. Deposit USDC → `Core.split` → assert `FT` and `RT` balances against `O_R`
3. Swap RT/FT on the v4 pool; assert the delta
4. Swap FT/cNGN on the Curve pool; assert slippage against `A`
5. `Core.recombine` back to USDC
6. Yearn vault: deposit USDC, `update_debt` into `SUSDSStrategy`, roll time, `report()`, assert NAV rose, redeem
7. Override the aggregator with `vm.mockCall` and assert the re-mark

The G-book (D10) needs no contract of ours. The Issuer's genesis seed already
left it holding the Curve LP token, and that balance is `S_G`; a later Guarantor
joins by calling `add_liquidity` itself. After the step-4 swap, assert `get_virtual_price()` rose by the fee the
pool charged, then `remove_liquidity` a fraction and assert both legs came back
pro rata — the Thm-2 unwind, inherited rather than implemented.

## Open questions the first tests answer

- **Curve NG accepts `fee = 0`.** `deploy_plain_pool` deployed a live pool with `fee = 0`
  at `0x110b17fcB15406B8155A7fc67D4a06f8595e7653` on the pinned fork block; the deployed
  pool's own `fee()` read back `0`, so the factory stored the literal value rather than
  clamping it to a floor. `CURVE_FEE` for Task 7 is therefore `0`, not the 1 bps fallback.
  Established by `test_curveAcceptsZeroFee` in `test/Probes.t.sol`.
- **`deploy_new_vault` is permissionless on the Base 3.0.4 factory.** `lp`, an address
  holding no roles, called it directly and got back a vault. Established by
  `test_yearnDeployNewVaultIsPermissionless` in `test/Probes.t.sol`.
- **Yearn's allocator honours a strategy's withdraw limit, so core solvency can gate
  `drawFloat`.** `TokenizedStrategy.withdraw` checks `assets <= _maxWithdraw(owner)` and
  reverts `ERC4626: withdraw more than max` *before* it calls `freeFunds`, and
  `_maxWithdraw` is where `availableWithdrawLimit` is consulted; `freeFunds` has exactly
  one call site, inside `_withdraw`, reachable only through `withdraw`/`redeem`. So the
  ceiling has no bypass, and `Core.drawFloat`'s own bound is the backstop behind it rather
  than the thing being relied on. The mechanism is `availableWithdrawLimit`, not a
  `maxWithdraw` override — `maxWithdraw` is `external` on the TokenizedStrategy singleton
  and cannot be overridden. Established by `test_allocatorCannotDrawCommittedFloat` in
  `test/FloatStrategy.t.sol`.
- **A v4 pool initialises with a static `fee` of `0` and no hook.** `openVpammPool` does it
  with `IHooks(address(0))` and `fee = 0`, and the pool then accepts a full-range position and
  prices it back at `O_R`. Established by `test_genesis_vpammOpensAtPrEqualsOr` in
  `test/Genesis.t.sol`.
- **A Yearn v3 allocation reaches `putFloat`, so the float pair really is rentable.** A vault
  the factory deployed, given roles and a deposit cap and a debt cap, moved an LP's whole
  deposit into the strategy on `update_debt` and the strategy passed it straight to the core:
  `A_U` read the full `100000000000` and the vault kept nothing idle. D11 asserted the shape
  fits; this is the shape being driven. Established by `test_genesis_endToEnd` in
  `test/Genesis.t.sol`.

Two remain open after genesis. Both belong to **milestone 2**, and neither is a question
genesis could have answered:

- **What `A` does the FT/cNGN pair want?** A measurement, not a choice, and `A` only shows
  itself once the pool is traded against. Genesis needs a pool that opens at parity, which
  any sane `A` gives; `SSAMM_A = 100` is the placeholder it uses. Milestone 2 step 4 is the
  first trade against it, so that is where the number comes from.
- **Does the strategy's claim on `nav()` survive a second funder?** `_harvestAndReport`
  returns the *whole* core's NAV as this one strategy's claim. That is exact at milestone 1
  and genesis is what makes it exact — `setFloatStrategy` binds one address once, `A_U` has
  no other source, and every `NAV_LP` term is seeded out of `A_U` — but nothing enforces it
  and no test pins it. Milestone 2 adds `SUSDSStrategy` to the same vault (step 6), which is
  the first time a second strategy exists, so the question has to be answered before that
  lands rather than after.

## What this does not prove

D9 and D11 close the custody gap the earlier draft carried: the core holds both
positions and books `NAV_LP`, exactly as `Valuations.nav` requires, and the
vault's claim runs through `nav()` rather than through position ownership. There
is no L-book contract to rent or write, because canon puts that custody
core-side.

What remains absent is the limit **policy** — `deltaMaxR`, `removableLiq`,
`depthCapacityUsd`, `partition`. `vifi-v4-hooks` carries these on `LBook`. They
are pure read-only math over pool state, so they belong in a library rather than
a contract, and nothing in either milestone needs them. Deferred, not solved.

The G-book needs nothing at all (D10). A Curve NG pool **is** its own ERC-20, so
the LP balance is `S_G`, `get_virtual_price()` is NAV per unit, fee accrual is
that price rising, and `remove_liquidity` is the balanced unwind — four
properties in **zero owned lines**, against the 370 LoC of hook `vifi-v4-hooks`
needed because v4 forces custody into the hook and Curve does not.

Cooldown τ stays absent: a bare LP token has no lockup, and no rentable vault
supplies one — Yearn's `profit_max_unlock_time` unlocks profit, not principal. τ
is the one Guarantor property that would cost owned lines (~80) if in scope.

Also unproven: the Guarantor lifecycle past genesis seeding (D2), async ERC-7540
epoch semantics — Yearn v3 is synchronous, so the settlement exit floor cannot be
expressed — and oracle integration, since D8 reads Chainlink rather than
`OracleZk`.

## Prior art, and the one thing that is not rentable

`vifi-v4-hooks` rents no vault infrastructure. It writes 1,526 LoC of it —
`VifiUSDC` (708), `RecallVault` (338), `IERC7540` (47) and an AYC adapter layer
(433) — and rents only the yield *venues* beneath: Sky PSM3, ERC-4626, Pendle SY.
Its split is the inverse of this design's.

Those 708 lines are not incidental. `VifiUSDC`'s own doc block defines them as
the async epoch model: deposits mint at `p = N/s`, redemptions are epoch-batched,
"the cutoff fixes quantity never price", fulfilment prices at `p_E = N/s`, and
what the float cannot pay settles pro-rata at the marks with the remainder
queued. Nothing rentable is async — Yearn, MetaMorpho and every ERC-4626 settle
at the live price-per-share, and ERC-7540 implementations exist but not behind a
permissionless factory. So the largest offloadable block in the protocol is the
one that cannot be offloaded. This POC does not rent it; it omits it (D2), and
that omission is the single biggest reason the ~350 versus 5,820 comparison
flatters this design.

Its `SkyPsmAdapter` is 78 LoC against the same PSM3 address recorded above,
which is the best available estimate for `SUSDSStrategy`.

## Conventions

The root `AGENTS.md` governs the production protocol, not this POC. What carries over:
the `0.8.30` pin, SPDX on line 1, Conventional Commits (hook-enforced, and `poc` is **not**
an allowed scope — use the scopeless form), `forge fmt`, `test/` mirroring `src/`, and
`test_<function>_<condition>` naming.

What does not: section and figlet banners, a central `Errors.sol`, `<Contract>Storage.sol`
bases, and NatSpec-on-the-interface-only. Those exist for an audited, upgradeable protocol
under EIP-170 pressure. None of that applies to a few hundred lines of fork-test code, and
the ceremony is part of what this POC is measuring the absence of. Errors are declared on the
contract that reverts with them.

**Core state-setting convention.** Every entry point that sets core state is gated on the
immutable `deployer` recorded at construction, and every *pointer* — the float strategy, each
pool — is once-only. This is not belt-and-braces: three separate reviews found the same
unguarded-setter gap independently, on `putFloat`/`drawFloat`, on `openSsammPool`, and on the
vpAMM pair. An unguarded setter is not a POC-scope shortcut, because the POC's central claim
is that the **core** custodies the positions, and a core whose pointers any address can set
custodies nothing.

## Layout

```
src/            Addresses, ChainlinkRateSource, FT, RT, Core, CoreFloatStrategy, interfaces/
test/           ForkFixture, TokenizedStrategyBootstrap, the probes, the genesis suite
DESIGN.md       this file
PLAN-M1-genesis.md
```

`TokenizedStrategyBootstrap` exists because Yearn's `BaseStrategy` delegatecalls a
hardcoded singleton address that holds no code on Base — Yearn's own comment calls it a
testing placeholder — and a delegatecall to a codeless address *succeeds* with empty
returndata, so an unpatched strategy constructs without initialising and then answers
nothing. The fixture deploys the real `TokenizedStrategy` and etches its runtime there. It
is a separate base rather than part of `ForkFixture` on purpose: the etch target is the
test contract's own nonce-2 `CREATE` slot, so whether the etch lands on empty code depends
on how many contracts have been deployed before it — putting it on `ForkFixture` would run
it in five suites that have no strategy and shift all of their addresses to share a helper
they never call.

The repository's existing `foundry.toml` needs one change, not none: `src = "src"`,
`test = "test"`, `libs = ["lib"]`, and its remappings already cover `@forge-std/`,
`@openzeppelin/` and `@uniswap/v4-core/` — the last unnarrowed, which matters because
`LiquidityAmounts` lives under `lib/v4-core/test/utils/`. What it did not cover is that
Yearn's `tokenized-strategy` is written against OpenZeppelin v4 (`Math.Rounding.Down`,
renamed `.Floor` in v5) while first-party code is on v5.6.1, so `@openzeppelin/` is
additionally remapped **in the `lib/tokenized-strategy/` context only**, onto that
submodule's own pinned v4.9.5. A context remapping is what keeps the two versions from
being a choice: Yearn's sources see theirs, ours see ours, and neither is patched.

`make poc-test` runs the suite against `--fork-url $RPC_BASE`, refusing to start if that
variable is unset: every test forks, so a run without it would be a green report on
nothing.
