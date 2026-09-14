# Redundancy audit — everything except `src/MetaVifi.sol`

Scope: 62 functions across 13 files under `/Users/matthew/Github/vifi/protocol-poc/src/`.

**How lines were counted.** Every figure below is *code* lines: the byte range piped through
`grep -vE '^\s*(///|//|\*|/\*|\*/)'` then `grep -vE '^\s*$'`. Comment lines and blanks are
excluded throughout — these files run 3:1 comment-to-code and raw counts are meaningless.
"Lines if collapsed" counts the replacement call sites plus the new helper, same way.

**Total recoverable: ~56 code lines.** The ranked table is at the end of section 1.

---

## 1. Duplicated code blocks

### D1 — `ViFiRouter`: the swap-params + `IncompleteFill` block, four sites (~36 lines) — LARGEST FINDING

Every one of the router's four swap paths builds the same `SwapParams` literal, threads
`_priceLimit(zeroForOne)` into it, calls `_swap`, and then asserts the specified leg filled
exactly. The block:

```solidity
uint256 <x>Paid;
(<x>Paid, <y>) = _swap(
    <key>,
    SwapParams({
        zeroForOne: zeroForOne,
        amountSpecified: <±int256(n)>,
        sqrtPriceLimitX96: _priceLimit(zeroForOne)
    }),
    <swapper>
);
if (<x>Paid != <n>) revert IncompleteFill(<x>Paid, <n>);
```

Sites and measured sizes:

| site | lines | code lines |
|---|---|---|
| `usdcToFiat` | `src/ViFiRouter.sol:160-172` | 12 |
| `fiatToUsdc` | `src/ViFiRouter.sol:208-220` | 12 |
| `swapRForF` | `src/ViFiRouter.sol:244-256` | 12 |
| `swapFForRExactOut` | `src/ViFiRouter.sol:280-293` | 13 |
| `_swap` itself | `src/ViFiRouter.sol:318-325` | 8 |
| **today** | | **57** |

The four differ only in: the key (`c.ssammKey` ×2, `c.vpammKey` ×2), the sign of
`amountSpecified`, the `swapper` (`address(this)` ×2, `core` ×2), and which returned leg the
fill assert compares. That last difference is only apparent: on an exact-input swap the
*specified* leg is `paid`, on an exact-output swap it is `received`, so all four assert the
same predicate — "the specified leg filled exactly" — and all four revert the same
`IncompleteFill(filled, requested)`.

**Collapse.** Absorb `_swap` into one private helper that takes `(key, zeroForOne,
amountSpecified, swapper)`, builds the literal, unlocks, and runs the fill assert off the sign
of `amountSpecified` (~15 code lines). Each site becomes 1 line, plus the checks that are
genuinely site-specific and stay put (`SlippageExceeded` in `usdcToFiat`, `MaxFInExceeded` in
`swapFForRExactOut`): 6 lines total across the four.

**After: 21. Net recovered: 36.**

**Safe?** Yes, and it is a behaviour-preserving fold, not a merge of two different rules.
Verified: no site passes a `sqrtPriceLimitX96` other than `_priceLimit(zeroForOne)`; no site
omits the `IncompleteFill` assert; `_swap` has exactly these four callers and no other. One
consequence worth naming — the four `forge-lint: disable-next-line(unsafe-typecast)` comments
carry *different* justifications (`src/ViFiRouter.sol:165` "18-dp token amount" vs `:214`
"free external input already bounded by `MAX_SWAP_AMOUNT` inside `SSAMMHook`"), so the casts
must stay at the call sites and only the params construction moves into the helper. That is
already how the count above is drawn.

### D2 — `FT.sol` and `RT.sol` are byte-identical below the header (~13 lines)

`diff` of the two files with `///` lines stripped reports exactly one differing line: the
`contract FT is ERC20 {` / `contract RT is ERC20 {` declaration. Everything else — the error,
the immutable, the constructor, the modifier, `mint`, `burn` — is character-for-character
the same. 19 code lines each, 38 total.

The only thing that distinguishes them is the two-line `@notice` ("the fiat-tracking leg of a
split" vs "the reserve leg of a split"). There is no behavioural difference at all.

**Collapse — two options, and they are not equivalent.**

- *Shared abstract base*, `contract FT is <Leg>` / `contract RT is <Leg>` with a
  three-line constructor forward each. After: 19 (base) + 3 + 3 = 25. **Net recovered: 13.**
- *One contract deployed twice.* After: 19. Net 19 — but this **loses a compile-time
  guard**. `MetaVifi.Currency` types its two fields as `FT ft;` / `RT rt;`
  (`src/MetaVifi.sol:180-181`) and the file then pairs them through 30+ `ftIsCurrency0`
  ternaries; collapsing to one type makes every one of those pairings type-check when
  transposed. `ViFiFactory:205-206` types them the same way.

**Recommendation: the base, not the merge.** The 6 extra lines buy the type distinction back.
It also means the `onlyCore` / `NotMetaVifi()` mismatch (section 5) gets fixed once instead of
twice.

### D3 — `ViFiFactory`: `sqrt(mulDiv(num, Q192, den))` in both price helpers (~3 lines)

`_sqrtPriceX96` (`src/ViFiFactory.sol:426-429`, 4 code lines) and `_ssammParityPriceX96`
(`:465-473`, 9 code lines) end in the same two statements:

```solidity
uint256 ratioX192 = <cond> ? Math.mulDiv(A, Q192, B) : Math.mulDiv(B, Q192, A);
return uint160(Math.sqrt(ratioX192));
```

**A docblock records a reason for the split and it should be respected, but read what it
actually defends.** `src/ViFiFactory.sol:436-438`: *"This is why `_sqrtPriceX96` above is not
reused: it answers a different question (FT against RT at a rate) and needs no decimal
correction precisely because that pair has no gap."* That defends not calling one *function*
from the other — the two answer different questions and must keep separate names. It does not
defend duplicating the arithmetic *below* both questions. A shared `_sqrtRatioX96(num, den)`
leaves both named functions in place, each one line shorter, and leaves the docblock true.

After: 3 (shared) + 3 + 4 = 10. **Net recovered: 3.** Low value; listed because it is the
only place in the factory where the same three tokens appear twice.

### D4 — the ssAMM leg order is derived from scratch in five places (~3 lines, but this is a structural finding)

The registry stores `ftIsCurrency0` for the **vpAMM** key (`MetaVifi.Currency.ftIsCurrency0`,
written at `ViFiFactory:219`) and stores **no twin for the ssAMM key**. So the same fact is
re-derived by address comparison at:

- `src/ViFiFactory.sol:327` — `V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft)`
- `src/ViFiFactory.sol:393` — `V4Currency.unwrap(c0) == ft`
- `src/ViFiRouter.sol:159` — `address(c.ft) < c.rwaFiat`
- `src/ViFiRouter.sol:207` — `c.rwaFiat < address(c.ft)` (the same fact, negated)
- `src/MetaVifi.sol:1275` — re-sorts `(ft, rwaFiat)` to check the registered key

`ViFiRouter`'s own docblock names the asymmetry (`:123-125`): *"unlike `vpammKey`, the
registry stores no `ftIsCurrency0` twin for `ssammKey`."*

**Collapse:** store the ssAMM twin at registration the way the vpAMM one is stored. Deletes
three derivation lines and one negation. **Net recovered: ~3** — the value here is not lines,
it is that four independent derivations of one boolean is exactly the shape that produced the
two zero-leg decimal bugs `SSAMMHook._toWad`'s docblock records (`src/SSAMMHook.sol:423-427`).
Safe, but it changes the `Currency` struct, which is `MetaVifi`'s.

### D5 — `USDC_TO_WAD = 1e12` declared twice (1 line)

`src/ViFiFactory.sol:59` and `src/MetaVifi.sol:296`, identical value, identical trailing
comment `// 6 dp -> 18 dp`. Two homes for one number. **Net recovered: 1.**

### Duplication found and DELIBERATELY NOT collapsed

- **The three AYC adapters are clean.** This was the flagged hot spot; it is not one. The base
  carries the gate, the basis, the ceiling and the whole USDC-facing surface; each subclass is
  three hooks. `BaseAYCAdapter`'s header states the axis in as many words (`:11-12`): *"THE
  SPLIT IS CORE-FACING VERSUS VENUE-FACING, not 'shared code'."* The only echo between the two
  subclasses is `_grossValueUSD` (`ERC4626Adapter.sol:79-83` and `SusdsAdapter.sol:54-58`, 5
  code lines each): read a balance, return 0 if empty, price the balance back. That is a
  three-statement shape, but the balance source (`vault.balanceOf` vs `SUSDS.balanceOf`) and
  the pricing call (`vault.previewRedeem` vs `PSM.previewSwapExactIn`) differ, and collapsing
  it needs a rate-source abstraction that would cost more than 10 lines to save 5. **Do not
  collapse.**
- **`isSynchronous()` returning `true` in both subclasses**, with an `abstract` declaration in
  the base — 1 statement ×2. A default of `true` in the base removes both. The base's docblock
  refuses this and states why (`src/BaseAYCAdapter.sol:97-100`): *"D24 requires it of every
  venue, and forcing each subclass to answer means a queued-redemption venue is refused at
  admission rather than at the first swap that cannot settle. A default of `true` would let a
  new venue inherit the claim without anyone deciding it."* **Do not collapse.** (See section 4
  — nothing in `src/` reads it, which is a separate problem.)
- **`SSAMMHook._getAmountIn` / `_getAmountOut` reserve read-modify-write** —
  `(uint256 r0, uint256 r1) = (reserve0, reserve1); … reserve0 = r0 ± amount0; reserve1 = r1 ±
  amount1;` at `:187/203-204` and `:241/245-246`. Same shape, opposite sign, and the bodies
  between the read and the write are entirely different. Both are immovable OZ virtuals.
  Net 0.
- **`ViFiFactory.seedCurrency`'s per-leg pull-and-approve** (`:341-345`, 4 statements over 2
  legs). A `_pullAndApprove` helper costs the 4 lines it saves. Net 0.
- **`GenesisMath.construct` called twice with the same shape** (`ViFiFactory:201` and `:315`).
  Deliberate: `seedCurrency`'s docblock (`:254-261`) explains that `W_F` is *reconstructed*
  from the registered params and the recorded `genesisOr` rather than stored, because a live
  re-derivation would ask for the wrong number. **Do not collapse.**
- **`modifier onlyCore` + `error NotCore`, verbatim in two hierarchies** —
  `src/ViFiRouter.sol:86-89` and `src/BaseAYCAdapter.sol:44-47`, 4 code lines each, identical
  down to the error name. No shared base is available or wanted (`BaseAYCAdapter` is an
  adapter root, `ViFiRouter` implements `IUnlockCallback`). Net 0 — reported in section 5
  as vocabulary, not as recoverable lines.

### Ranked

| # | finding | net lines |
|---|---|---|
| D1 | Router: four swap sites → one `_swapExact` | **36** |
| D2 | `FT`/`RT` → shared abstract base | **13** |
| D3 | Factory: shared `_sqrtRatioX96` primitive | 3 |
| D4 | Store the ssAMM `ftIsCurrency0` twin | 3 |
| D5 | `USDC_TO_WAD` declared twice | 1 |
| | **total** | **56** |

---

## 2. Thin wrappers

### Earn their frame — a name is the product

- **`ViFiRouter._priceLimit`** (`:382-384`). One expression, four callers, no guard. It names
  "the tightest valid bound in the direction this swap moves price, which is deliberately NOT
  slippage control" — a distinction the docblock spends nine lines on and which a bare
  `zeroForOne ? MIN+1 : MAX-1` at four call sites would erase. **Keep.**
- **`SSAMMHook._toWad`** (`:428-430`). One expression, six callers. Docblock records the
  measured reason (`:423-427`): *"two independent conversions of an 18-dp / 6-dp pair is
  precisely the defect that produced two separate zero-leg bugs in this design's
  predecessor, so every call site goes through here rather than scaling inline."* **Keep.**
- **`SsammMath._within1`** (`:70-72`). One expression, two callers. Names the convergence
  predicate; inlining puts `a > b ? a - b <= 1 : b - a <= 1` inside two Newton loops where it
  reads as arithmetic rather than as a termination test. **Keep.**
- **`SsammMath._mulDiv`** (`:78-82`). Three statements, three callers, all inside `y`.
  Documented (`:74-77`): it repeats OZ's own overflow test so the failure surfaces as
  `OutOfDomain` rather than a bare `Panic(0x11)`. Note the deliberate asymmetry — `d` uses raw
  `Math.mulDiv` and `y` uses the guarded one; the same docblock says why (`:22-24`): *"`d` can
  never produce a dInvariant this triggers on (D <= x + y always), but `y` takes dInvariant as
  a free input."* **Keep both, and keep them different.**
- **`ViFiFactory._checkHookPermissions`** (`:491-494`). Two statements, one caller. Names the
  security boundary that replaced the factory-wide hook immutable when D30 was reversed;
  20 lines of docblock hang off it. **Keep.**
- **`SSAMMHook.wadScales`** (`:475-477`). One expression returning two storage slots. Its own
  docblock justifies exposure (`:468-474`) and there is a real `src/` consumer at
  `ViFiFactory:329`. **Keep.**

### Do not earn it as written

- **`ERC4626Adapter.withdrawableNow`** (`:61-63`) — `return vault.maxWithdraw(address(this));`.
  One expression, no guard, **zero `src/` callers**, one test call
  (`test/ERC4626Adapter.t.sol:146`, asserting it returns 0). Its own docblock warns the answer
  is a lie on the default venue (`:48-52`): *"on the **default venue it returns 0**, and that
  zero is a lie … So **zero here does not mean illiquid**, and a caller must not gate on it."*
  A wrapper whose docblock forbids acting on its result, with no production caller, is a
  measurement note wearing a function's clothes. Inlining costs nothing because nothing calls
  it. **Either delete it, or keep it and let the name carry the warning** — the current name
  says "how much you can withdraw now", which is exactly the reading the docblock spends five
  lines refuting. This is the single strongest naming decision in the adapter set.
- **`ViFiRouter._swap`** (`:318-325`) — two statements, four callers. It earns a name today,
  but under D1 all four callers become the new `_swapExact` and this stops being a layer.
  **Absorb, do not keep.**
- **`SSAMMHook.reserves`** (`:442-444`) — one expression, zero `src/` callers, 15 test call
  sites. Gives the internal ledger a read path; see section 4.

### Immovable, listed for completeness

`SSAMMHook._getSwapFeeAmount` (`return 0`), `MetaVifiFloatStrategy._deployFunds` /
`_freeFunds` / `_harvestAndReport` / `availableWithdrawLimit` — all one-expression bodies, all
overrides of a vendor virtual (OZ `uniswap-hooks`, Yearn `BaseStrategy`). Shape is not ours to
change. All four of `MetaVifiFloatStrategy`'s functions are in this class, so that file has
nothing to propose.

---

## 3. Layer pairs whose names do not say what distinguishes them

One line each, stating the actual distinguishing fact. No names proposed.

**`SsammMath.d` / `SsammMath.y`** — `d` solves the invariant from *both* reserves; `y` solves
*one reserve* from the other reserve plus a given invariant. Inverse directions of one
equation, and the two single letters carry the whole distinction.

**`SSAMMHook.wadScale(currency)` / `SSAMMHook.wadScales()`** — singular/plural is the only
visible difference; the real one is *time*: `wadScale` is a pure function of the token's live
`decimals()` and answers **before** the pool is bound, `wadScales` reads the pair **frozen at
binding**. Both exist because of a strict ordering fact — the parity price is an argument to
`initialize`, which is what freezes the pair — documented at `:445-452`.

**`SSAMMHook._toWad` / `_fromWad`** — direction, plus one asymmetry the names hide: only
`_fromWad` loses precision and therefore only `_fromWad` takes a `roundUp` argument. Going up
is exact; coming down is a policy decision.

**`SSAMMHook._getAmountIn` / `_getAmountOut` / `_getUnspecifiedAmount`** — the first two read
as swap-direction names and are not: they are *add liquidity* and *remove liquidity*. The
third is the actual swap. All three names are OZ's virtuals and **immovable** — flagged here
because the rename exercise must not give the surrounding code a vocabulary that makes these
three look like one family.

**`ViFiRouter._settle` / `_take`** — `_settle` pays a leg the pool is owed (negative transient
delta); `_take` collects a leg the pool owes (positive delta). Both are v4's own words and
both no-op on the leg the swap did not touch. Distinction is the sign, not the direction of
travel.

**`ViFiRouter.swapRForF` / `swapFForRExactOut`** — not just direction: the first is
exact-**input**, the second exact-**output with a cost cap** (`maxFIn`). Only one of the two
names carries its exactness, so the pair reads as symmetric when it is not.

**`ViFiRouter.{usdcToFiat, fiatToUsdc}` / `ViFiRouter.{swapRForF, swapFForRExactOut}`** — the
distinguishing fact is **permission and span**: the first pair is permissionless, end-to-end,
and crosses *two* pools; the second is `onlyCore`-gated, single-pool, and exists to be driven
by `MetaVifi`. Nothing in either pair's name says "public route" or "gated executor". (See
section 4 — this pair may not survive the de-permissioning follow-up at all.)

**`ViFiFactory.createCurrency` / `seedCurrency`** — different actor and different money:
`createCurrency` is deployer-gated, deploys both legs, opens both pools, and draws real USDC
out of the protocol's float; `seedCurrency` is issuer-gated, touches no protocol money, and
moves the Issuer's *own* `W_F` into the ssAMM to open `S_G`. The shared `Currency` suffix
implies two steps of one operation by one party.

**`ViFiFactory._openSsamm` / `_openVpamm`** — which pool, and consequently: whether a hook is
involved, whether a decimal gap must be priced across, and whether `ftIsCurrency0` is
*returned* (`_openVpamm`) or *discarded* (`_openSsamm`, which computes it at `:393` and drops
it — see D4).

**`ViFiFactory._sqrtPriceX96` / `_ssammParityPriceX96`** — the first prices a **rate** between
two tokens that share a decimal domain; the second prices **unit value parity** across a
decimal gap and is the only one that reads the hook. The docblock at `:431-438` is explicit
that `1 << 96` would be wrong for the second.

**`BaseAYCAdapter.{deposit, withdrawExact, valuationInUSDC}` / `{_deploy, _withdraw,
_grossValueUSD}`** — the axis is stated in the header (`:11-12`): core-facing versus
venue-facing. The public half speaks USDC, adds the gate, the basis bookkeeping and the
plausibility ceiling; the hook half speaks the venue's own asset and adds nothing. **The
naming convention for that axis is inconsistent across the three pairs**: `deposit`/`_deploy`
and `withdrawExact`/`_withdraw` change the *verb*, `valuationInUSDC`/`_grossValueUSD` changes
the *noun and the qualifier*, and only one of the six names mentions the asset at all.

**`BaseAYCAdapter.deposit` / `withdrawExact`** — `deposit` is exact-in, `withdrawExact` is
exact-out; only one names its exactness. The docblock (`:63-67`) says the exactness is *the
primitive*, not a convenience, and that it is why ERC-5115 was declined — which makes the
silent half of the pair the surprising one.

**`ERC4626Adapter.withdrawableNow` / `BaseAYCAdapter.valuationInUSDC`** — one answers what the
venue would **pay right now** (liquidity, unobservable on the default venue), the other what
the position is **worth** (rate, clamped by the ceiling). Both are USDC 6dp and both read as
"how much money is here".

**`FT` / `RT`** — fiat-tracking leg versus reserve leg, and **nothing in the code says so**:
the two files are byte-identical below their headers (D2). The entire distinction lives in one
`@notice` line per file and in the Solidity type name.

---

## 4. Over-exposure

Consumers verified by grepping `src/`, `test/` for each accessor. `script/` exists as a
directory only — it is **empty**, so no deployment script consumes any of this.

### Zero consumers anywhere (`src/` or `test/`) — public getters nothing reads

| symbol | file |
|---|---|
| `core` | `src/ViFiRouter.sol:80` |
| `poolManager` | `src/ViFiRouter.sol:76` |
| `meta` | `src/ViFiFactory.sol:119` |
| `deployer` | `src/ViFiFactory.sol:121` |
| `core` | `src/BaseAYCAdapter.sol:27` |
| `maxGainBps` | `src/BaseAYCAdapter.sol:33` (read internally at `:92`, never through the getter) |
| `core` | `src/FT.sol:12`, `src/RT.sol:12` |
| `core` | `src/MetaVifiFloatStrategy.sol:13` (read internally, never through the getter) |
| `feed` | `src/ChainlinkRateSource.sol:15` |
| `maxAge` | `src/ChainlinkRateSource.sol:16` (`test/Mint.t.sol:187,193` mention it in *comments* only) |

`ViFiFactory.poolManager` is the one exception in this family: it is read at
`ViFiFactory:135` — but off `meta_`, i.e. it is `MetaVifi`'s getter being consumed, not the
factory's own.

### Zero `src/` consumers, test-only

| symbol | test sites | note |
|---|---|---|
| `SSAMMHook.reserves()` | 15 (`SsammHook.t` 9, `Factory.t` 6) | the only read path to the internal ledger; a plausible product surface, but nothing first-party asks |
| `SSAMMHook.MINIMUM_LIQUIDITY` | 14 | used inside the contract as a constant, never through the getter |
| `SSAMMHook.shares` mapping | 17 | this is the G-book (`S_G` per holder), so public reads are arguably the point |
| `SSAMMHook.amplification` | 5 | `A^ss`, read internally at `:188`/`:321` |
| `BaseAYCAdapter.principal` | 11 | the cost basis |
| `BaseAYCAdapter.isSynchronous()` | 4 | **see below** |
| `ERC4626Adapter.withdrawableNow()` | 1 | **see section 2** |
| `ERC4626Adapter.vault` | 3 | all three are `vm.mockCall` targets (`Impairment.t:243`, `Realization.t:236`, `Termination.t:356`) |

**`isSynchronous()` deserves a callout.** `BaseAYCAdapter` makes it `abstract` specifically so
a venue must answer it, and the docblock says the point is that *"a queued-redemption venue is
refused at admission rather than at the first swap that cannot settle"* (`:98-99`). But there
is **no admission code**: nothing in `src/` — `MetaVifi` included — ever calls it. The
enforcement it exists for is the deferred core-side registry the same header names as arriving
"with the second venue" (`:18-19`). It is a correctly-designed hook with its consumer not yet
built; that is worth knowing before naming it, because the name should survive the registry
landing.

### Real `src/` consumers — keep exposed

`SSAMMHook.totalShares` (`MetaVifi:1884`, through `MetaVifi`'s own three-line `ISsammHook`
declaration rather than an import — documented at `MetaVifi:32-37` to avoid pulling in the v4
hook stack) · `SSAMMHook.wadScale` (`ViFiFactory:470`) · `SSAMMHook.wadScales`
(`ViFiFactory:329`) · `BaseAYCAdapter.valuationInUSDC` / `deposit` / `withdrawExact`
(`MetaVifi`) · `ViFiFactory.createCurrency` / `seedCurrency` · `ViFiRouter.usdcToFiat` /
`fiatToUsdc` · `ChainlinkRateSource.rate` (via `IRateSource`).

### Exists only to serve the `MetaVifi` ↔ `ViFiRouter` coupling

**`ViFiRouter.swapRForF` and `ViFiRouter.swapFForRExactOut`** — both `external onlyCore`, both
called from exactly two places in `src/MetaVifi.sol` and nowhere else. They are the
`onlyCore`/`onlyRouter` gate made into a public surface: `MetaVifi` delegates its swap
*mechanism* to the router and the router gates the delegation back to `MetaVifi`. If the
follow-up de-permissions the router, these two are the surface that changes shape — either
they lose `onlyCore` and become general swap entry points (at which point `IncompleteFill`
becomes a caller-facing guarantee rather than an internal assertion), or they move into
`MetaVifi` and stop existing. **Do not name them as though the current gate is permanent.**
The same applies, one step down, to `SwapCallbackParams.swapper` — the router's own docblock
(`:52-60`) records that generalizing it from a hardcoded `core` to a field *removed* a
defence, and that what now stands behind it is only v4's guarantee that `unlockCallback`
reaches the address that called `unlock`.

---

## 5. Stale vocabulary

The half-rename is wider than the `FT`/`RT` instance in the brief.

**The same reference has two different names in different files.** `ViFiFactory` calls it
`meta` (`MetaVifi public immutable meta`, `:119`); `ViFiRouter`, `FT`, `RT`, `BaseAYCAdapter`
and `MetaVifiFloatStrategy` all call it `core`. `MetaVifiFloatStrategy:13` is the sharpest
instance — `MetaVifi public immutable core;`, the new type and the old name in one
declaration.

**`FT.sol` / `RT.sol`** — the flagged case, present identically in both files:
`error NotMetaVifi();` (`:10`) beside `modifier onlyCore()` (`:18`) beside
`address public immutable core` (`:12`), with the revert at `:19` reading
`if (msg.sender != core) revert NotMetaVifi();`. Three vocabularies in four lines. D2's shared
base fixes it in one place.

**`ViFiRouter`** — `error NotCore()` (`:67`), `error ZeroCore()` (`:71`),
`address public immutable core` (`:80`), `modifier onlyCore()` (`:86`), and then five
`MetaVifi(core)` casts in the bodies (`:153`, `:154`, `:157`, `:204`, `:223`, `:241`, `:277`).
The file already knows the type's real name and uses the old one for the variable.

**`BaseAYCAdapter`** — `error NotCore()` (`:23`), `error ZeroCore()` (`:24`),
`address public immutable core` (`:27`), `modifier onlyCore()` (`:44`). Identical to
`ViFiRouter`'s, character for character (see D6 in section 1).

**Prose.** "the core" appears throughout the docblocks as a role noun — `BaseAYCAdapter`'s
header ("the only asset the core holds", "the core actually calls"), `ExitMath`'s ("The core
is the only caller"), `SsammMath`'s, `SSAMMHook`'s, `FT`/`RT`'s ("minted only by the core"),
`ViFiFactory`'s ("hands the whole thing to `MetaVifi`, which keeps custody" — this one is
already migrated). Prose "the core" may well be the right *role* word to keep even after the
*contract* is `MetaVifi`; that is a decision for the rename, not drift to fix blindly. The
identifiers above are drift.

**Not stale, worth noting anyway:** `ViFiFactory.NotDeployer` / `NotIssuer` are the only two
gate errors in the set named after the *actor* rather than after the contract; `NotCore` and
`NotMetaVifi` are named after the *callee*. Three conventions across five gates.
