# Redundancy audit: `src/MetaVifi.sol`

## Method

Every line count below is **non-comment, non-blank source lines**. Produced by stripping
`//` lines, `/* */` blocks and trailing `//` comments from `src/MetaVifi.sol`, retaining
original line numbers.

- File: **3,347 lines** total, **803 code lines**. The file is **76% comment**.
- Confirms the brief's warning: any count taken over raw lines is off by a factor of ~4.
- Duplicate detection: exact n-gram scan over the whitespace-normalised stripped stream at
  k = 5, 4, 3, then manual near-duplicate reading of every hit's neighbourhood.
- Compiled size, read from the existing `out/MetaVifi.sol/MetaVifi.json` artifact (no rebuild):
  **26,603 deployed bytes**, i.e. **2,027 over EIP-170**, exposing **47 ABI functions**.
  This is what makes category 4 cost real money rather than taste.

**Total recoverable: ~65 code lines (8.1% of the 803).** Ranked table at the end.

---

# 1. DUPLICATED CODE BLOCKS

### D1. `_mintVpamm` / `_pushVpamm` — 47 code lines across two functions, ~32 merged. **−15**

- `_mintVpamm` `src/MetaVifi.sol:2002-2033` = **25 code lines**, 1 caller (`registerCurrency:1303`).
- `_pushVpamm` `src/MetaVifi.sol:2072-2098` = **22 code lines**, 1 caller (`addDepth:950`).

Shared verbatim (confirmed by the n-gram scan at k=3 and k=5):

```
(int24 lower, int24 upper) = _fullRange(key.tickSpacing);       // 2006 / 2074
uint160 sqrtLower = TickMath.getSqrtPriceAtTick(lower);
uint160 sqrtUpper = TickMath.getSqrtPriceAtTick(upper);
(uint160 sqrtPriceX96,,,) = poolManager.getSlot0(key.toId());
(uint256 offer0, uint256 offer1) = <orient> ? (ftLeg, rtLeg) : (rtLeg, ftLeg);
liq = LiquidityAmounts.getLiquidityForAmounts(sqrtPriceX96, sqrtLower, sqrtUpper, offer0, offer1);
paid0 = SqrtPriceMath.getAmount0Delta(sqrtPriceX96, sqrtUpper, liq, true);
paid1 = SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtPriceX96, liq, true);
IERC20(V4Currency.unwrap(key.currency0)).safeTransfer(address(positionManager), paid0);   // 2021 / 2086
IERC20(V4Currency.unwrap(key.currency1)).safeTransfer(address(positionManager), paid1);
bytes[] memory params = new bytes[](3);
params[1] = abi.encode(key.currency0, paid0, false);                                       // 2030 / 2093
params[2] = abi.encode(key.currency1, paid1, false);
positionManager.modifyLiquidities(abi.encode(actions, params), block.timestamp);
```

**14 of 22 lines identical.** The differences are four:

1. the v4 action (`MINT_POSITION` vs `INCREASE_LIQUIDITY`);
2. `params[0]`'s encoding (key/lower/upper/owner vs `tokenId`);
3. `_mintVpamm` reads `positionManager.nextTokenId()` (`:2019`) and returns it;
4. `_pushVpamm` early-returns `(0,0)` on `liq == 0`; `_mintVpamm` does not, and its caller
   throws `NoLiquidityMinted(id)` at `registerCurrency:1312`.

**Collapsing is safe.** Merged signature
`_addVpamm(PoolKey memory key, bool ftIsCurrency0, uint256 existingTokenId, uint256 ftLeg, uint256 rtLeg)`,
with `existingTokenId == 0` as the mint sentinel. Verified: `PositionManager.nextTokenId = 1`
(`lib/v4-periphery/src/PositionManager.sol:121`), so id 0 is never a live position.

The two subtleties that could have made it unsafe, both checked and both fine:

- **The state at the mint call site.** `_mintVpamm` takes a `PoolKey memory` rather than a
  `Currency storage` because at `registerCurrency:1303` the registry entry does **not yet
  exist** — `currencies[id] = c` is not written until `:1382`, and `c.tokenId` is unknown
  until the periphery hands it back. The merged helper must therefore keep the memory-key
  form. `_pushVpamm` already pays for that copy today (`PoolKey memory key = c.vpammKey;`
  at `:2073`), so nothing regresses.
- **The zero-liquidity policy split.** `_pushVpamm`'s docblock (`:2054-2059`) records the
  rule: "a genesis that deployed nothing is a failure, a top-up that could not afford a
  unit of liquidity is not". That rule lives in the **callers**, not in these two bodies —
  `registerCurrency` throws, `addDepth` does not — so hoisting the `liq == 0` early return
  into the merged helper preserves it exactly, and additionally saves the mint path a
  doomed external call before its revert.

The `_pushVpamm` docblock at `:2062` already concedes the duplication in prose: "The costs
are computed the way `_mintVpamm` computes them and for the same reasons." That is a
comment doing a function's job.

Merged shape: `_addVpamm` ≈ 28 lines + a 4-line `_pushVpamm` orientation wrapper = **32 vs 47.**

---

### D2. The R-location invariant. **5 sites, not 6. −11**

`grep -n RLocationInvariantViolated` returns **six** hits, but one is the error declaration
at `:246`. The **throw sites are five**:

| site | function | local name |
|---|---|---|
| `:622-625` | `expansion` | `pooled` |
| `:759-762` | `contraction` | `rPooled` |
| `:957-960` | `addDepth` | `pooled` |
| `:1069-1072` | `_removeDepth` | `pooled` |
| `:1783-1786` | `terminate` | `pooled` |

Each is **4 code lines**; **20 today**. The exact-4-line n-gram scan finds only 4 of the 5
because `contraction` alone calls its local `rPooled` — an unforced naming inconsistency
that is itself worth fixing at rename time.

```
uint256 pooled = c.rt.balanceOf(address(poolManager));
if (c.rt.totalSupply() != pooled + c.zR) {
    revert RLocationInvariantViolated(c.rt.totalSupply(), pooled + c.zR);
}
```

**Collapsing is safe.** All five sit at the *end* of the mutating body, after every ledger
write, and all five assert the same postcondition `S_R == X_R + Z_R`. The in-code comments
say as much and cross-reference each other — `addDepth:954` "the same reassertion
`expansion` and `contraction` make", `_removeDepth:1068` "FRE-PI's P step, as in
`addDepth`", `terminate:1780` "`addDepth`'s and `removeDepth`'s". There is **no docblock
anywhere recording a measured reason for the copies**; the ordering argument is identical
at all five.

A 4-line `_assertRLocation(Currency storage c) internal view` + 5 one-line calls = **9 vs 20.**

Bytecode note: this is the exact shape `_notTerminated`'s docblock (`:498-503`) measured at
**160 bytes saved** for a delegated body emitted 8 times. Five copies of a 4-line body with
two external `totalSupply()` reads each is a larger emission than that one was.

---

### D3. The v4 tick preamble. **5 sites confirmed. −7**

Two variants, both real:

**Variant A — `key`-shaped, 4 lines each, exact match at `:2006`, `:2074`, `:2120`**
(`_mintVpamm`, `_pushVpamm`, `_pullVpamm`):

```
(int24 lower, int24 upper) = _fullRange(key.tickSpacing);
uint160 sqrtLower = TickMath.getSqrtPriceAtTick(lower);
uint160 sqrtUpper = TickMath.getSqrtPriceAtTick(upper);
(uint160 sqrtPriceX96,,,) = poolManager.getSlot0(key.toId());
```

**Variant B — `pid`-shaped, 3 lines each, exact match at `:2162`, `:2815`**
(`_reserves`, `_marks`):

```
(int24 lower, int24 upper) = _fullRange(c.vpammKey.tickSpacing);
PoolId pid = c.vpammKey.toId();
(uint160 sqrtPriceX96,,,) = poolManager.getSlot0(pid);
```

Variant B then re-derives what variant A holds in locals, calling
`TickMath.getSqrtPriceAtTick` *twice inside* the `getAmountsForLiquidity` argument list —
also an exact 3-line repeat at `:2166` and `:2820`:

```
(uint256 amt0, uint256 amt1) = LiquidityAmounts.getAmountsForLiquidity(
    sqrtPriceX96, TickMath.getSqrtPriceAtTick(lower), TickMath.getSqrtPriceAtTick(upper), liq
);
```

Today: 12 (A) + 6 (B) + 6 (the two wrapped `getAmountsForLiquidity` calls) = **24**.

A single `_priceFrame(PoolKey memory key) returns (PoolId pid, int24 lower, int24 upper,
uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96)` = 10 lines; the five sites
become 1 line each, and the two variant-B `getAmountsForLiquidity` calls collapse to one
line apiece because `sqrtLower`/`sqrtUpper` are now in hand. **10 + 7 = 17 vs 24.**

**Safe**, with one caveat worth stating rather than assuming: all five reads are
`slot0`-at-the-instant reads inside one transaction, and three of them
(`_mintVpamm`/`_pushVpamm`/`_pullVpamm`) then *mutate liquidity*. `modifyLiquidity` never
touches `slot0` — stated in `_pushVpamm:2046` ("PRICE-PRESERVING BY CONSTRUCTION ...
`modifyLiquidity` does not touch `slot0`") and again in the `lockedD` docblock at `:167` —
so hoisting the read one frame earlier cannot change any value. This is the one place in
the file where a "looks identical, runs at a different point" hazard could have bitten, and
the contract's own documented invariant closes it.

This finding is modest in lines because the frame is only 3-4 lines wide. Its real weight is
that **five functions each independently decide what "the position's price frame" means.**

---

### D4. `_reserves` is `_marks` minus fees. **−6**

- `_reserves` `:2161-2170` = **10 code lines**, 3 callers (`contraction:719`, `terminate:1736`, `residualDepth:3077`).
- `_marks` `:2813-2829` = **17 code lines**, 2 callers (`navLP:2759`, `navL:3033`).

`_marks:2815-2822` is `_reserves:2162-2168` line-for-line except that `_marks` keeps the
two fee-growth returns of `getPositionInfo` that `_reserves` discards with `(uint128 liq,,)`.
Both then apply the same orientation swizzle (`_reserves:2169`, `_marks:2824`), `_marks`
adding `owed0`/`owed1` into it.

Widen `_reserves` to also return `(liq, fg0Last, fg1Last, pid, lower, upper)` and let
`_marks` call it: `_marks` drops 8 lines for 1, `_reserves` grows ~2 in its signature, and
its three existing callers each keep to one line with leading commas. **Net −6.**

Safe: both are `view`, both read the same pool position under the same
`(pid, positionManager, lower, upper, bytes32(c.tokenId))` key, and neither mutates.

---

### D5. `_escrowTotal` / `_liveEscrowTotal`. **−6**

- `_escrowTotal` `:2266-2271` = **6 lines**, callers `_impairmentResidual:2356`, `markYield:2668`.
- `_liveEscrowTotal` `:2300-2307` = **8 lines**, callers `_absorbStage:2497`, `markYield:2699`.

The n-gram scan pairs their loop heads exactly (`:2301` / `:2329`). The whole difference is
one line: `if (c.terminated) continue;` at `:2304`. One `_escrowTotal(bool liveOnly)` — or a
shared inner — is **8 vs 14**, and behaviourally identical: `_impairmentResidual` needs
terminated entries counted (their dollars are still custodied), `_absorbStage` and
`markYield`'s gain loop need them excluded, and that stays a caller's choice either way.

---

### D6+D7. The `deployer` gate and the four one-shot setters. **−8 combined**

`if (msg.sender != deployer) revert NotDeployer();` appears **10 times**: `:523`, `:533`,
`:543`, `:554`, `:833`, `:859`, `:939`, `:1015`, `:1103`, `:1175`. There are three `only*`
modifiers in this file (`onlyFloatStrategy`, `onlyFactory`, `onlyRouter`) — each gating one
or two functions — and **no `onlyDeployer`**, which gates ten. The most-used gate is the
only one written out by hand.

An `onlyDeployer` modifier delegating to an `_onlyDeployer()` body is 6 lines and removes
10. **−4**, and it is the precise shape `_notTerminated`'s docblock argues for at
`:498-503`: "this takes a parameter, does a mapping lookup and hangs on EIGHT doors — so an
inlined body is emitted eight times ... 160 bytes". Ten sites is more than eight.

Separately, the four setters `:522-558` are **24 code lines** whose own docblocks say
"Mirrors setFloatStrategy exactly" (`:530`), "Mirrors setFactory and setFloatStrategy
exactly" (`:540`), "Mirrors setFactory and setRouter exactly" (`:550`). Each is:

```
if (msg.sender != deployer) revert NotDeployer();
if (<slot> != address(0)) revert <X>AlreadySet();
if (<arg> == address(0)) revert Zero<X>();
<slot> = <arg>;
```

A `_bindOnce(address current, address next)` helper takes it to ~20. **−4 more.**

**Caveat, flag before acting:** collapsing the guards means collapsing eight error selectors
(`FloatStrategyAlreadySet`/`FactoryAlreadySet`/`RouterAlreadySet`/`AdapterAlreadySet` and
their four `Zero*` siblings) into two. That is an ABI change, and AGENTS.md section 12
treats selectors as something integrators may already hold. It is a real bytecode win at
2,027 bytes over EIP-170, but it is the user's call, not a mechanical cleanup.

---

### D8. The parked-exercise row, written twice with a *policy difference*. **−2 lines, high drift value**

This is the one the brief warned to look for: **it looks identical and it is not.**

`_removeDepth:1055-1066` (8 lines) and `terminate:1757-1765` (9 lines) share five lines
exactly — the k=5 scan pairs `:1062` with `:1761`:

```
c.zR -= rExercised;
c.zF -= requiredF;
c.sU -= usdcToHub;
c.hU += usdcToHub;
_burn(c, requiredF, rExercised);
```

and two more above them (`requiredF = mulDiv(rExercised, rate, 1e18)`,
`usdcToHub = rExercised / USDC_TO_WAD`). **Seven identical lines.** The difference is the
one line in between:

- `_removeDepth:1059` — `if (requiredF > c.zF) revert ParkedFiatShortfall(requiredF, c.zF);` — **refuses**.
- `terminate:1757-1758` — `exercisable = mulDiv(c.zF, 1e18, rate); rExercised = min(exercisable, c.zR);` — **caps**.

Same canon row (P8's exercise), opposite failure policy. Collapsing the seven shared lines
into `_exerciseParked(Currency storage c, uint256 rExercised, uint256 rate) returns (uint256 usdcToHub)`
is **15 vs 17** — a trivial line win, but it is the single highest-value consolidation in
the file for correctness reasons. `_removeDepth`'s docblock states canon's rule at
`:977-981`: "`Z_R` leaves only by exercise-with-fiat (neutral) or termination cancellation —
no naked burn". Two copies of that row is exactly how a future correction lands in one of
them. The `_escrow` docblock makes this argument about itself at `:2251` — "having one
definition is what stops the next term arriving in some of the places it belongs" — and
then this row is left with two.

---

### D9. Fee booking. **−2**

`_splitFee` + credit is an exact 3-line repeat at `:730` and `:1855`:

```
(uint256 alphaShare, uint256 betaShare) = _splitFee(c, fee);
c.qU += alphaShare;
c.bU += betaShare;
```

preceded at both sites by `uint256 fee = Math.mulDiv(<base>, c.gamma, 1e18);` (`:723`,
`:1854`). The bases legitimately differ (`contraction` charges the redeemed amount,
`_mint` the gross input), but everything after the `fee` is computed is identical. A
`_bookFee(Currency storage c, uint256 base) returns (uint256 fee)` is **8 vs 10**, and
removes the chance of `alpha`/`beta` being credited differently on the two sides.

---

### D10. The float-ceiling draw. **−2**

Exact 3-line repeat at `:794` (`drawFloat`) and `:835` (`pushToHub`):

```
uint256 max = maxDraw();
if (amount > max) revert DrawExceedsMax(amount, max);
aU -= amount;
```

A third, variant copy at `registerCurrency:1294-1298` (`committed`, `max`, revert,
`aU -= committed`). Three sites for canon's access invariant. **−2.**

---

### D11. `P_R` and `S_R`, computed inline. **Does NOT recover lines — reported for drift only**

`Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply())` appears at `:718`
(`contraction`), `:1037` (`_removeDepth`), `:1740` (`terminate`) and `:3314` (`pR`), with a
fifth variant at `:3080` (`residualDepth`, using a hoisted `sF`).
`c.rt.totalSupply() / USDC_TO_WAD` appears at `:1139`, `:2865`, `:3292`.

**The inlining is documented and deliberate.** `_removeDepth:1034` states it: "P_R, inlined
for the reason `contraction` inlines it: `pR(id)` would repeat the `_currency` lookup this
line has already paid for." That is the identical argument `_realizationShare`'s docblock
makes at `:2360-2365` (10 bytes, 18,852 gas) — but there, the fix was an internal overload
taking the already-resolved value; here, no such overload was written.

Adding `_pR(Currency storage c)` and `_sR6(Currency storage c)` *costs* ~3 lines net. Report
as a **naming/consistency gap, not a line recovery**: the file has a documented pattern for
exactly this ("the variant that takes the resolved thing") and applies it in one place and
not the other four. See §3 item 7.

---

### D12. The two-pass pro-rata drain. **Not safely collapsible — reported for naming**

`realizeForLoss:1497-1520` (14 lines) and `_absorbStage:2495-2519` (19 lines) share a
control skeleton the n-gram scan pairs exactly at `:1498`/`:2500`:

```
uint256 remaining = need;
for (uint256 pass = 0; pass < 2; pass++) {
    for (uint256 i = 0; i < n && remaining > 0; i++) {
        ...
        uint256 want = pass == 0 ? Math.mulDiv(need, <weight>, <total>) : remaining;
        if (want > <have>) want = <have>;
        if (want > remaining) want = remaining;
        ...
        remaining -= <taken>;
    }
}
```

Seven lines of identical skeleton. The weight differs (`liquidCapacity(id)/total` vs
`_escrow(c)/eTotal`) and so does the effect (drive `_removeDepth` vs decrement a ledger
row). Collapsing needs internal function pointers, which cost bytecode on a contract
already 2,027 bytes over the limit — **I do not recommend it.** Report it because
"pro-rata pass then greedy mop-up" is one algorithm with two names, and the rename should
say so.

---

### D13. Registry sweeps. **Not safely collapsible — reported for consistency**

Six loops over `currencyIds`: `_escrowTotal:2266`, `_liveEscrowTotal:2300`,
`_vaultClaimTotal:2328`, `liquidCapacityTotal:3201`, `markYield:2702`, `navL:3031`. All
share `uint256 n = currencyIds.length; for (uint256 i = 0; i < n; i++)`, ~12 lines of
skeleton. Solidity cannot parameterise the bodies cheaply. D5 is the one pair of the six
that genuinely collapses.

---

# 2. THIN WRAPPERS THAT DO NOT EARN THEIR FRAME

Internal call-site counts below were measured by regex over the comment-stripped stream, so
docblock mentions are excluded.

### Does not earn it

**`oR(bytes32 id)` `:3344-3346`** — `return _currency(id).rateSource.rate();`
One expression, no added guard beyond `_currency`. **0 internal callers, 0 production
consumers.** Test-only: 9 files, ~30 call sites. Cost to inline: tests call
`core.currency(id).rateSource.rate()`. Recovers 2 code lines **and one ABI selector**, which
on a contract 2,027 bytes over EIP-170 is the point. It names the oracle print, but the
print is one dereference from a field the ABI already exposes through `currency(id)`.

**`navLP(bytes32 id)` `:2758-2761`** — `(uint256 position,) = _marks(id); return position / USDC_TO_WAD;`
**0 internal callers** (`navL` calls `_marks` directly at `:3033`), **0 production
consumers.** Test-only: `Factory`, `FloatStrategy`, `Genesis` ×7, `Mint` ×2, `Termination` ×2.
It adds only the 6-dp floor. The weakest of the public views. Recovers 2 lines + a selector;
if the tests genuinely want it, `internal` plus one line on the existing test harness
(`test/MetaVifiHarness.sol`) is the cheaper shape.

### Earns its keep — a NAME, at one line

These are the cases the brief flagged. Do not propose deleting them; rename them.

**`cU(bytes32 id)` `:3251-3253`** — `return _headroom(_currency(id));`
0 internal, 0 production, but it is **canon's `C_U`**, and the `Currency` struct docblock at
`:107-110` sends the reader here explicitly: "It is read through `cU(id)`, and the reasoning
is in `_headroom`." The frame is the name. The problem is not the wrapper — it is that the
quantity has *two unrelated names* (see §3 item 4).

**`dMark(bytes32 id)` `:3339-3341`** — `return pR(id) + rho(id);`
2 internal callers (`terminate:1741`, `_marks:2826`). Canon's `D = P_R + rho`. Earns its
name. One real cost, not a reason to delete: it pays `_currency(id)` **twice**, once inside
`pR` and once inside `rho` — the same waste `_realizationShare`'s docblock measured at
18,852 gas and fixed with a resolved-value overload. A `_dMark(Currency storage)` would pay
it once.

**`lambda(bytes32 id)` `:3275-3278`** — canon's `λ`. 0 internal, 0 production, `Lambda.t.sol`
×22. Its docblock chain (`:308-325` on `EPSILON`) records two measured fences on it. Keep.

**`realizationShare(bytes32 id)` `:3235-3237`** — one expression, 0 internal callers, but the
`Realized` event's own docblock (`src/interfaces/IMetaVifi.sol`) names it as the operator's
read: "Which VFEs actually paid is read off the `MetaVifi.realizationShare` view against
`MetaVifi.liquidCapacity`, per entry." Documented surface. Keep.

**`maxDraw()` `:2245-2247`** — `return aU;`. 3 internal callers + `MetaVifiFloatStrategy`.
Its docblock at `:2234-2244` argues the name well ("The ceiling became correct by the bucket
leaving, which is the argument for fixing a ledger rather than a getter"). **But `aU` is
`public`**, so the ABI carries two selectors returning the identical word, and the test suite
uses both — 77 `.aU()` calls and 24 `.maxDraw()` calls. That is not a wrapper problem, it is
an exposure problem: see §4.

**`_escrow` `:2257`** (1 expression, 4 callers) — docblock at `:2247-2255` argues the frame
explicitly and cites the bug it prevented (`00e1ef7`, the two-term `c.sU + c.hU` that was
correct only while `gamma = 0`). Keep.

**`_fullRange` `:2152`** (2 statements, 5 callers), **`_burn` `:1962`** (2 statements, 3
callers), **`_deployToHeadroom` `:2181`** (2 statements, 2 callers, docblock at `:2171`:
"factored out because it has TWO callers rather than for symmetry"), **`aycValue()` `:2722`**
(adds the zero-adapter guard, 6 internal callers). All earn their frames.

**`_notTerminated` `:505-507`** — 1 statement, 1 caller. **JUSTIFIED-BUT-BADLY-NAMED.**
Docblock `:498-503` quotes the measurement verbatim: *"MEASURED at `optimizer_runs = 200`
with `via_ir`: inlined 25,751 bytes, delegated 25,591, so the departure buys 160 bytes."*
Do not collapse. See §3 item 3 for the name.

### Single-caller frames that are not thin

`_mint` (`:1852`, 9 lines, 1 caller), `_vaultClaimTotal` (`:2328`, 7 lines, 1 caller),
`_feesOwed` (`:2800`, 12 lines, 1 caller, `unchecked` rationale documented at `:2793-2797`),
`_fundedR` (`:2948`, 5 lines with a real branch, 1 caller), `_mintVpamm` / `_pushVpamm`
(1 caller each — but see D1). All carry real bodies; none is a candidate for inlining.

One asymmetry worth naming rather than fixing: **`_mint` exists and its exit-side mirror does
not.** `expansion` delegates its VARQ leg to `_mint:1852`; `contraction` writes the same
shape — fee, split, credit, ledger moves — inline at `:718-746`. The frame exists on one
side of a symmetric pair only.

---

# 3. LAYER PAIRS WHOSE NAMES DO NOT SAY WHAT DISTINGUISHES THEM

One line each, stating what actually differs. No names proposed.

1. **`realizationShare(bytes32)` `:3235` / `_realizationShare(uint256 capacity)` `:2371`** —
   the internal takes an **already-measured `liquidCapacity`**; the public measures it.
   *(JUSTIFIED. `:2360-2365`: a guard calling the public view "would pay `liquidCapacity(id)`
   a second time for a number it is holding — MEASURED at 18,852 gas on a three-entry
   registry, and 10 BYTES more than this shape besides." Do not collapse.)*

2. **`removeDepth(bytes32,uint256)` `:1010` / `_removeDepth(bytes32,uint256)` `:1032`** —
   the external carries **two access gates** (`msg.sender != deployer`, `notTerminated`); the
   internal is the ungated row so `realizeForLoss:1517` can drive it.
   *(JUSTIFIED, `:1019-1031`.)*

3. **`notTerminated(bytes32)` modifier `:491` / `_notTerminated(bytes32)` `:505`** —
   the modifier is the **placement**, the function is the **body emitted once** instead of
   eight times. *(JUSTIFIED, measured 160 bytes.)*

4. **`cU(bytes32 id)` `:3251` / `_headroom(Currency storage c)` `:2864`** —
   the public **takes an id and resolves it**, the internal **takes the resolved entry** —
   the same distinction as item 1, but here the two layers are given **entirely different
   words** for one quantity (canon's `C_U` vs "headroom"), so the `_` prefix is not even
   available to carry it. `_headroom` has 7 internal callers; `cU` has 0.

5. **`lambda(bytes32 id)` `:3275` / `_lambda(Currency storage c, uint256 rate)` `:2912`** —
   the internal takes an **already-read oracle print** (so `_mintLegs:1938` prices at the
   same print it mints against, within one call); the public reads the oracle itself.
   Same "takes X" job on the `_` as item 1, undeclared.

6. **`currency(bytes32)` `:3306` / `_currency(bytes32)` `:3300`** —
   the external returns a **memory copy for ABI consumers**; the internal returns a **storage
   pointer** *and* carries the `UnknownCurrency` existence check. The `_` is doing three jobs
   at once: internal, storage-not-memory, and asserts-existence.

7. **`pR(bytes32 id)` `:3312` / the four inline copies at `:718`, `:1037`, `:1740`, `:3080`** —
   the distinguisher is that **there is no `_pR`**. `_removeDepth:1034` documents why the
   copies exist ("`pR(id)` would repeat the `_currency` lookup this line has already paid
   for") — which is item 1's justification, reached by inlining instead of by an overload.
   The absence is the finding.

8. **`_mint(bytes32 id, uint256 usdcIn)` `:1852` / `_mintLegs(Currency storage c, uint256 usdcIn)` `:1934`** —
   `_mint` **resolves the id, charges `gamma`, and pulls the USDC**; `_mintLegs` issues the
   two legs against an **already-net amount on an already-resolved entry**. "Legs" carries
   half the distinction; the fee and the cash movement are the other half and are unnamed.
   Both are `_`, so the prefix distinguishes nothing here.

9. **`_impairmentResidual()` `:2354` / `_realizationNeed()` `:2413`** —
   `_realizationNeed` is `_impairmentResidual` **past the vault claim**, with the two
   refusals attached (`ForcedRealizationNotRequired`, `NoLiquidCapacity`) and the pro-rata
   denominator added. Neither name says one is the other's continuation.

10. **`_mintVpamm` `:2002` / `_pushVpamm` `:2072`** —
    the distinguisher is **whether a position exists yet**, which is why one takes a
    `PoolKey memory` (the registry entry is not written until `registerCurrency:1382`) and
    the other a `Currency storage`. "mint" vs "push" names the **v4 action**, not the state
    precondition that forces it.

11. **`_fund(uint256)` `:2221` / `_bookFriction(uint256)` `:2194`** —
    `_fund` **moves assets and returns the slippage**; `_bookFriction` **charges that
    slippage to `aU`**. They are called as one expression at 2 of 3 sites
    (`_bookFriction(_fund(x))`, `:756`, `:798`). Neither name says they are two halves of
    one row.

12. **`maxDraw()` `:2245` / `aU` `:390`** —
    **nothing distinguishes them.** `maxDraw()` returns `aU` verbatim; both are in the ABI.

13. **`_escrowTotal()` `:2266` / `_liveEscrowTotal()` `:2300`** —
    whether **terminated entries count**. *Listed as the counter-example: this pair's names
    DO say what distinguishes them, and the `_` is doing only "internal". This is the shape
    the other twelve should reach.* (`_escrow`/`_escrowTotal` and
    `liquidCapacity`/`liquidCapacityTotal` are correct for the same reason: `Total` = the
    registry sum.)

14. **`realizeForLoss`'s pass loop `:1502` / `_absorbStage` `:2494`** —
    **what is drained** (position equity through P8 vs one ledger row) and **the pro-rata
    weight** (liquid capacity vs escrow). Identical two-pass skeleton; neither name says
    "pro-rata pass then greedy mop-up".

---

# 4. OVER-EXPOSURE

The compiled artifact exposes **47 ABI functions** in **26,603 deployed bytes — 2,027 over
EIP-170**. Consumers below were measured by stripping comments from every `.sol` under
`src/` and `test/` and matching `<receiver>.<method>(` against the receivers actually bound
to `MetaVifi` (`core`, `core_`, `meta`, `meta_`, `fresh`, `genesisCore`, `custodies`,
`unbound`). There is **no `script/` directory in this repo**, so "production consumer" means
a non-test contract under `src/`.

### The whole production surface is 9 entries

| function | production consumer |
|---|---|
| `currency` | `src/ViFiRouter.sol` ×4, `src/ViFiFactory.sol` ×1 |
| `usdc` | `src/ViFiRouter.sol:154` |
| `expansion` | `src/ViFiRouter.sol:157` |
| `contraction` | `src/ViFiRouter.sol:223` |
| `registerCurrency` | `src/ViFiFactory.sol` |
| `putFloat` / `drawFloat` / `maxDraw` / `navL` | `src/MetaVifiFloatStrategy.sol` |

**The other 38 ABI entries have no consumer outside the test suite.** Most are legitimate
operator doors (`terminate`, `realizeForLoss`, `markYield`, `deployIdle`, `addDepth`,
`removeDepth`, `pushToHub`, `pullFromHub`, `deployHubToHeadroom`, `convertExcessHeadroom`,
the four setters). The list below is only the ones that are **`public view` with zero
internal callers as well** — surface that exists purely to be read from outside, and that
nothing outside except tests reads.

| function | internal callers | production | test consumers |
|---|---|---|---|
| **`navLP(bytes32)`** `:2758` | **0** | **0** | `Factory`, `FloatStrategy`, `Genesis` ×7, `Mint` ×2, `Termination` ×2 |
| **`oR(bytes32)`** `:3344` | **0** | **0** | 9 files, ~30 sites |
| `cU(bytes32)` `:3251` | 0 | 0 | 11 files, ~93 sites — **documented surface**, `Currency` docblock `:110` points here |
| `lambda(bytes32)` `:3275` | 0 | 0 | `Lambda.t.sol` ×22 only — **documented**, fenced from both sides |
| `realizationShare(bytes32)` `:3235` | 0 | 0 | `Realization` ×16, `Termination` ×7 — **documented** in the `Realized` event |

`navLP` and `oR` are the two with no documented external rationale. Both are §2 thin-wrapper
findings as well; counted once, in the total below.

### Public with a real internal life but no production consumer

Narrowing these would work but buys less, and each is a canon-named read the suite leans on:

- `aycValue()` `:2722` — 6 internal callers; external is test-only (`Ayc` ×21, `Impairment` ×12, +5 files).
- `liquidCapacityTotal()` `:3201` — 2 internal callers; external is `Realization` ×8, `Termination` ×1.
- `residualDepth(bytes32)` `:3075` — 2 internal callers; external is `Depth` ×8, `Realization` ×8, `Termination` ×4. It is the documented explanation of `RemovalExceedsResidual`.
- `rr(bytes32)` `:3290` — 1 internal caller (`convertExcessHeadroom:1141`, as a revert argument); external is `Headroom.t.sol` ×4 only.
- `pR` / `rho` / `dMark` — 2, 3 and 2 internal callers; external is test-only across 6-9 files each. All three are canon symbols.

### Two exposure defects worth naming separately

**`maxDraw()` and `aU` are two selectors for one word.** `aU` is `public` (`:390`) and
`maxDraw()` (`:2245`) returns it unchanged. The suite uses both — **77 `.aU()` calls, 24
`.maxDraw()` calls** — so a reader cannot tell from a call site which concept was meant.
One of the two should be the door; the ledger docblock at `:357-389` and the ceiling
docblock at `:2234-2244` describe genuinely different concepts, and today both resolve to
the same slot read.

**`currencyIds` is half-exposed.** The `public bytes32[]` getter (`:402`) gives element
access but **not `length`** — Solidity does not generate one for a public array. This is not
a theoretical gap: `test/BackingBound.sol`'s docblock records working around it — *"The
Sigma is taken over ids the caller names rather than off `currencyIds`, which exposes no
length"*. So the array is public enough to cost a selector and not public enough to
enumerate. Six test sites use it, all `currencyIds(i)` with a literal index.

---

# RANKED TOTAL

| # | Finding | Today | After | Recovered |
|---|---|---|---|---|
| D1 | `_mintVpamm` / `_pushVpamm` merge | 47 | 32 | **15** |
| D2 | R-location invariant ×5 | 20 | 9 | **11** |
| D6+D7 | `onlyDeployer` + one-shot setter binding | 34 | 26 | **8** |
| D3 | v4 tick preamble ×5 | 24 | 17 | **7** |
| D4 | `_marks` built on a widened `_reserves` | 27 | 21 | **6** |
| D5 | `_escrowTotal` / `_liveEscrowTotal` | 14 | 8 | **6** |
| §2/§4 | delete or narrow `navLP` + `oR` | 6 | 0 | **6** |
| D8 | `_exerciseParked` (removeDepth / terminate) | 17 | 15 | **2** |
| D9 | `_bookFee` (expansion / contraction) | 10 | 8 | **2** |
| D10 | `_drawFromFloat` (drawFloat / pushToHub / registerCurrency) | 9 | 7 | **2** |
| | **TOTAL** | | | **≈65 code lines, 8.1% of 803** |

Zero-or-negative line recovery, reported for drift and naming only: **D11** (`P_R`/`S_R`
inlined at 7 sites — costs ~3 lines to fix), **D12** (the two-pass drain skeleton — needs
function pointers, not worth the bytecode), **D13** (six registry sweeps — not
parameterisable in Solidity).

Do not touch, measured and documented: **`_realizationShare`** (10 bytes, 18,852 gas,
`:2360-2365`) and **`_notTerminated`** (160 bytes, `:498-503`). Both are correct splits with
names that hide the reason — §3 items 1 and 3.

Flag before acting: **D7's** error-selector collapse (8 → 2) is an ABI change under
AGENTS.md section 12, not a mechanical cleanup.
