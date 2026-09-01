# POC: renting the protocol

> Design spec for the `poc/` tree. Status: **awaiting review**. Nothing here is built yet.

## Thesis

Every leg of ViFi that an already-deployed protocol can perform should be
performed by that protocol, not by code we write and audit. What survives that
subtraction is the protocol's irreducible core. This POC measures what survives.

The number to beat is `vifi-v4-hooks`, which implements the same protocol on
deployed Uniswap v4 in **5,820 LoC** of first-party Solidity. This design's
owned surface estimates at **~350 LoC**.

## Decisions

| # | Decision | Rationale |
|---|---|---|
| D1 | Clean room: `poc/` imports nothing from `protocol/src/` and nothing from `vifi-v4-hooks` | The build enforces it: `poc/` is its own foundry project with no remapping that reaches `../src`. The maths canon (`core-maths.md`, `core-maths-modular.md`, msml) stays readable — we are re-wiring the protocol, not reinventing it |
| D2 | Success bar: deposit → SPLIT → swap both legs → RECOMBINE → vault redeem, with idle USDC earning and marking into NAV | Guarantor lifecycle deferred |
| D3 | Fork tests only, against Base mainnet | Every counterparty real, fully reproducible, nothing left standing to operate |
| D4 | vpAMM = vanilla full-range Uniswap v4 pool (RT/FT), no hook | Confirmed by `vifi-v4-hooks`: a vanilla pool suffices for this leg |
| D5 | ssAMM = Curve stableswap-ng pool (FT/cNGN) | Chosen over Aerodrome on evidence — see below |
| D6 | The USDC vault is a Yearn v3 vault from the permissionless factory | Yearn owns share math, withdrawal queues, roles, and the debt allocator |
| D7 | One yield strategy: sUSDS via Sky PSM3 | sUSDe rejected on evidence — see below |
| D8 | `O_R` = CBN rate, sourced from the Chainlink NGN/USD feed | Chainlink tracks the CBN NFEM window to 0.005% — see below |
| D9 | Pool liquidity is seeded by the test harness, not by a ViFi actor | Scopes the POC to the swap legs; consequences under *What this does not prove* |
| D10 | The G-book **is** the Curve LP token: `S_G` ≡ LP balance, no vault | A Curve NG pool is its own ERC-20, so custody, claims, NAV and balanced unwind are native to the token. The G-book reaches **zero owned lines**; a vault on top would add a dependency and remove no code. D9 still holds for the vpAMM leg |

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

| Contract | Purpose | Est. LoC |
|---|---|---|
| `FT.sol`, `RT.sol` | ERC-20s, mint/burn gated to the splitter | ~50 |
| `Splitter.sol` | `split`: `u USDC → u·O_R FT + u·λ RT`; `recombine`: `x RT + x·P_R FT → x USDC`; reads `O_R` through a one-function rate interface | ~150 |
| `SUSDSStrategy.sol` | Yearn TokenizedStrategy over PSM3: `_deployFunds`, `_freeFunds`, `_harvestAndReport` | ~120 |
| `interfaces/` | Hand-written minimal interfaces for PoolManager, Curve factory/pool, Yearn factory/vault, the aggregator | ~80 |

`O_R` is read through a one-function interface so the source is swappable for
`OracleZk` without touching the splitter.

## The round trip, as a test

One fork test is the spec:

1. Harness funds an actor and seeds both pools (D9)
2. Deposit USDC → `Splitter.split` → assert `FT` and `RT` balances against `O_R`
3. Swap RT/FT on the v4 pool; assert the delta
4. Swap FT/cNGN on the Curve pool; assert slippage against `A`
5. `Splitter.recombine` back to USDC
6. Yearn vault: deposit USDC, `update_debt` into `SUSDSStrategy`, roll time, `report()`, assert NAV rose, redeem
7. Override the aggregator with `vm.mockCall` and assert the re-mark

The G-book (D10) rides on steps 1 and 4, and needs no contract of ours. A
Guarantor adds liquidity to the Curve pool and holds the LP token; that balance
is `S_G`. After the step-4 swap, assert `get_virtual_price()` rose by the fee the
pool charged, then `remove_liquidity` a fraction and assert both legs came back
pro rata — the Thm-2 unwind, inherited rather than implemented.

## Open questions the first tests answer

- Does Curve NG accept `fee = 0`? 1 bps is demonstrably live; `0` is unverified
- Is `deploy_new_vault` permissionless on the Base 3.0.4 factory, or role-gated?
- What `A` does the FT/cNGN pair want? A measurement, not a choice
- Can a v4 pool be initialised with a static `fee` of `0` and no hook?

## What this does not prove

`vifi-v4-hooks` stubs pool funding the same way this design does — `LBook`'s
claimant is "the vault (the deployer here stands in)", every liquidity entry
point is `onlyOwner`, and its README lists "genesis = owner seed" under
*Prototype choices (marked, never canon)*. So harness-seeded liquidity (D9) is
not the divergence from prior art.

The divergence is that **no contract owns the position.** `vifi-v4-hooks` spends
~780 LoC — `BaseBook` (97), `LBook` (314), the G-book inside `SSAMMHook` (370) —
making a book the position owner inside the PoolManager and ledgerizing claims
over it: `sL` (canon `S_L`), `totalNavUt`, `navUt`, `rho`, `deltaMaxR`,
`removableLiq`, `depthCapacityUsd`, `partition`, and a balanced two-leg
withdrawal through `remove` that is the Thm-2 unwind condition. Owning the
position is also what makes fee accrual v4-native, with no collection plumbing.

None of that exists here. This POC proves the swap legs route and price
correctly through rented AMMs; it does not prove ViFi's capital structure can
custody the LP positions, and `S_L`, `NAV_LP` and the price-preserving unwind
are absent rather than approximated.

The G-book is the exception, and D10 takes it. A Curve NG pool **is** its own
ERC-20, so the LP balance is the claim ledger (`S_G`), `get_virtual_price()` is
NAV per unit, fee accrual is that price rising, and `remove_liquidity` is the
balanced unwind. All four arrive in **zero owned lines**, absorbing the G-book
that cost `vifi-v4-hooks` 370 LoC of hook — v4 forces custody into the hook,
Curve does not. The vpAMM position is also
custodiable: minted through the **v4 PositionManager**
(`0x7C5f5A4bBd8fD63184577525326123B519429bDc`, `name()="Uniswap v4 Positions
NFT"`, `poolManager()` matching ours) it is a transferable ERC-721. It is not
*fungible*, so a claim ledger over it needs either an ALM's ERC-20 shares
(Arrakis, Bunni and Gamma all ship v4 vault products; addresses unverified) or a
thin share ledger of our own.

Two of the book's properties come free from renting rather than being
implemented: pro-rata share redemption removes both legs proportionally, which
is the Thm-2 unwind condition, and whoever owns the position accrues its fees.
What stays ours is the limit *policy* — `deltaMaxR`, `removableLiq`,
`depthCapacityUsd`, `partition` — which is pure read-only math over pool state
and belongs in a library, not a stateful contract. Renting the ledger also makes
claimants permissionless, which is an economics decision against Def 10
premium-seeding, not a wiring detail.

Cooldown τ stays absent under D10 for a simpler reason: a bare LP token has no
lockup, and neither does any rentable vault that could hold one — Yearn v3's
`profit_max_unlock_time` unlocks profit, not principal. So the G-book proves
custody, claims, NAV, fee accrual and unwind, and not the exit clock. τ is the
one Guarantor property that would cost owned lines (~80) if it were in scope.

Also unproven: the rest of the Guarantor lifecycle (D2), async ERC-7540 epoch semantics
(Yearn v3 is synchronous, so the settlement exit floor cannot be expressed), and
oracle integration (D8 reads Chainlink, not `OracleZk`).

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

## Layout

```
poc/
  foundry.toml        own project; no remapping reaches ../src
  DESIGN.md           this file
  src/                FT, RT, Splitter, SUSDSStrategy
  interfaces/         minimal external interfaces
  test/               the fork round trip
```

Root `Makefile` gains `poc-test`, running the suite against `--fork-url $RPC_BASE`.
