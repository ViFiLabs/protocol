# M2b — position custody and the singleton's retirement

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Retire the milestone-1 single-currency surface, correct what `nav()` books for the vault, and mint the vpAMM position through Uniswap's rented `PositionManager`.

**Architecture:** The registry becomes the only way a currency exists. `nav()` becomes `navL()` and books the L-book alone — the float, each currency's vpAMM position, and **both parked books**, `V_F(Z_F)` and `V_R(Z_R)` — while circulating `W_F` and the whole G-book stay out. `split` stops handing R to users and mints into the parked layer instead, which is what makes `S_R = X_R + Z_R` true and Proposition 9's partition close. The position stops being minted directly through `PoolManager.unlock` and becomes an ERC-721 held by `MetaVifi`.

**Tech Stack:** Foundry, Solidity 0.8.30, Uniswap v4 (`v4-core`, `v4-periphery`), Base mainnet fork.

**Spec:** [`DESIGN-custody.md`](DESIGN-custody.md) — D21, D26, amended below.

## Spec amendments this plan makes

| # | Amendment | Why |
|---|---|---|
| D26a | `navL()` = `A_U + Σ [ V_P(id) + V_F(Z_F) + V_R(Z_R) ]`, where `V_P = V_R(X_R) + V_F(Y_F)` is the position mark. **`W_F` and the whole G-book are excluded.** | Canon's `NAV_LP` (`core-maths.md:660`) is `Q_U + C_U + H_U + V_P + V_F(Z_F) + V_R(Z_R)`. In this POC `Q_U = 0` (no fees) and `H_U = 0` (no hub), and `C_U = ζ·Δ^gen_U` never leaves `aU`, so it is already counted as float — leaving the two parked terms. `V_F(W_F)` is `NAV_U`, the circulating-currency liability, and is not vault equity |
| D26b | **`V_R(Z_R)` is booked, not asserted away.** Marked `ρ/D`, never at par | Prop 9's exhaustiveness rests on `S_R = X_R + Z_R` with `X_R` inside `V_P` and **`Z_R` directly in `NAV_LP`** (`:673`); Prop 8's identity fails by exactly `V_R(Z_R)` without it (`:667`). Decisive on its own: `V_P`'s balanced push moves protocol-owned R from the parked book into the pool at live `ρ`, so excluding `Z_R` while including `V_R(X_R)` would mint NAV out of a location change and let the Allocator move the share price by shuffling inventory. Par would double-count against `Z_F` — the pair realizes par, `V_R(z) + V_F(z·P_R) = z` |
| D21a | D21's rationale is **recorded as narrowed**. It was decided against *building two ERC-4626 vaults*, where renting won. Against the direct custody that already exists it does not: `PositionManager` is `ERC721Permit_v4 + Permit2Forwarder + BaseActionsRouter`, so the migration adds owned integration code for a position `MetaVifi` already owns. **The user reaffirmed the migration after being shown this**, so it proceeds — but the thesis accounting must record it as a cost, not a saving | Honesty about what the POC is measuring |

## Global Constraints

- Solidity pinned `0.8.30`; SPDX MIT on line 1 of every file.
- **Style is `DESIGN.md`'s "Conventions" section, NOT the repo's `CLAUDE.md`/`AGENTS.md`.** No section banners, no figlet headers, no central `Errors.sol`, no `<Contract>Storage.sol` split. Errors declared on the contract that reverts with them. This deviation is deliberate and governs every POC commit.
- Verified Base addresses live in `src/Addresses.sol`, each with the evidence that identified it; never a literal elsewhere.
- Fork tests inherit `ForkFixture` and pin `Addresses.FORK_BLOCK`. Run with `RPC_BASE=https://mainnet.base.org` inline. **Every task closes on a FULL `forge test` run, not `--match-contract`** — this project lost five tests for a day to a red baseline nobody saw.
- FRE-PI ordering on state-changing functions: checks, effects, then external calls.
- No bare `vm.expectRevert()` — pin the selector. This lineage has repeatedly shipped assertions that passed because an unrelated revert fired first.
- `forge fmt` clean; Conventional Commits, **scopeless**.
- Do not push.

**Baseline at plan start: 149 tests across 13 suites, HEAD `ef06c90`.**

## Verified facts, so nobody rediscovers them

- **`PositionManager` uses `_mint`, not `_safeMint`** (`lib/v4-periphery/src/PositionManager.sol:369`). `MetaVifi` does **not** need `onERC721Received`.
- **`_pay` (`:528-535`) takes Permit2 only when `payer != address(this)`.** If `MetaVifi` transfers FT/RT to `PositionManager` first and settles with `payerIsUser = false`, PosM pays from its own balance by plain `transfer` and Permit2 never enters. **Prefer that route.**
- Permit2 on Base is `0x000000000022D473030F116dDEE9F6B43aC78BA3`, read live from `PositionManager.permit2()`. Only needed if the Permit2 route is chosen against the advice above.
- `Addresses.POSITION_MANAGER` already exists and is pinned by a fork assertion.

## File Structure

| File | Change |
|---|---|
| `test/Genesis.t.sol` | Migrated onto `createCurrency`/`seedCurrency`; the singleton flows go |
| `test/Float.t.sol`, `test/FloatStrategy.t.sol` | Migrated off the singleton where they use it |
| `src/MetaVifi.sol` | Singleton surface deleted; `nav()` → `navL()`; `tokenId` in the registry; minting moves to `PositionManager` |
| `src/MetaVifiFloatStrategy.sol` | Reports `navL()` |
| `src/ViFiFactory.sol` | Follows `registerCurrency`'s new shape |
| `src/MetaVifi.sol` | `split` mints into the parked books; `zF`/`zR` ledgers on the registry entry |
| `DESIGN-custody.md` | D26a, D26b and D21a recorded |

---

### Task 1: Migrate the suites off the singleton

**Files:** Modify `test/Genesis.t.sol`, `test/Float.t.sol`, `test/FloatStrategy.t.sol`

Tests only — `src/` is untouched, so the singleton still exists and the tree stays green throughout. A partial attempt at this exists on branch `wip/task67-migration`; read it before starting, and take from it only what still applies.

- [ ] **Step 1: Inventory first.** For each test calling `openVpammPool` or `seedVpamm`, write down in the report what it actually asserts. Three outcomes are legitimate: it ports to `createCurrency`/`seedCurrency`; its subject is the singleton's *guards*, which die with them (`test_seedVpamm_revertsIfNotDeployer` and friends); or it is scaffolding for something else and the leg is dropped. Decide per test — do not port mechanically.
- [ ] **Step 2: Port.** `test/Factory.t.sol` is the reference for driving the factory path.
- [ ] **Step 3: `test_genesis_endToEnd` is the one to be careful with.** It is the only test that drives the rented Yearn vault end to end. Its invariants must survive the migration intact; if one cannot be expressed against the factory path, say so explicitly rather than dropping it quietly.
- [ ] **Step 4: Full suite.** The count may change; every change must be accounted for per test.
- [ ] **Step 5: Commit** — `test: drive genesis through the factory rather than the singleton`

---

### Task 2: `split` mints into the parked layer

**Files:** Modify `src/MetaVifi.sol`, `test/Split.t.sol`

Canon, `core-maths.md:87`: R lives in exactly two places, `X_R` and `Z_R`, **both protocol-internal, never user-held** — and *"the parked books `(Z_R, Z_F)` are the only door to the pool: all vault-side liquidity routes USD ↔ `(Z_R, Z_F)` ↔ `(X_R, Y_F)`; **mint and exercise touch only the parked layer**"*.

Today `split(usdcIn, to)` mints **both** legs to a caller-chosen address (`src/MetaVifi.sol:219-226`), so users hold R and a third R location exists that canon's partition has no term for. Proposition 9's exhaustiveness fails as written. Separately, the USDC it pulls in enters **no ledger at all** — `aU` is untouched — so it mints claims against an escrow that is never booked.

- [ ] **Step 1: Write the failing test.** The property is that a mint creates no value and destroys none — it changes the location of dollars, not their amount:

```solidity
/// @dev Both legs land in the parked books and nothing leaves the protocol. The VALUE
/// property — that navL rises by exactly the dollars in — is Task 4's, once the marks
/// exist; this task pins the locations.
function test_split_mintsIntoTheParkedBooks() public {
    bytes32 id = _createNgn();
    MetaVifi.Currency memory before = meta.currency(id);
    meta.split(id, 10_000e6);
    MetaVifi.Currency memory c = meta.currency(id);
    assertEq(c.zR - before.zR, 10_000e6 * 1e12, "the R leg parks, it does not leave");
    assertEq(c.zF - before.zF, Math.mulDiv(10_000e6 * 1e12, meta.oR(id), 1e18), "and so does the fiat leg");
    assertEq(c.rt.balanceOf(address(meta)), c.zR, "the core holds every parked R");
}
```

- [ ] **Step 2: Run and watch it fail** — today both legs go to a caller-chosen address.
- [ ] **Step 3: Implement.** Add `zF` and `zR` to the registry entry — genesis sets `zF = g.zF` and `zR = 0` — then make `split` currency-scoped and mint into them: `zR += rtOut`, `zF += ftOut`, tokens minted to `address(this)`. These two ledgers are this task's deliverable; Task 4 marks them. Book the incoming USDC — decide deliberately whether it joins `aU` or an escrow ledger of its own, and **say which and why in the report**; canon separates them (`M_U = A_U + Σ E_U(i)`, `:153`) and this POC has only `aU`.
- [ ] **Step 4: Remove the free `to`.** There is no recipient any more: nothing leaves the protocol. A user obtains `W_F` by swapping through the parked fiat, which is the router's job in M2d.
- [ ] **Step 5: Assert the invariant directly.** Add a test that the core holds all of `S_R`: `rt.totalSupply() == xR_pooled + zR`, with nothing anywhere else. This is `S_R = X_R + Z_R`, and it is what Prop 9 rests on.
- [ ] **Step 7: Full suite.** `test/Split.t.sol` asserts the old user-facing shape and must be migrated, not deleted — say per test what it asserts now.
- [ ] **Step 8: Commit** — `fix: split mints into the parked books, not to a user`

---

### Task 3: Delete the single-currency surface

**Files:** Modify `src/MetaVifi.sol`, `src/ViFiFactory.sol`

- [ ] **Step 1: Delete** `openVpammPool`, `seedVpamm`, the `ft`/`rt`/`vpammKey`/`ftIsCurrency0` fields, the no-arg `navLP()`/`vF`/`vR`/`dMark`/`oR`/`rho`/`pR` singleton views, their guards, and their errors.

Task 2 made `split` currency-scoped, so nothing should still read `ft`/`rt`. If something does, that is a Task 2 miss — say so rather than reintroducing a singleton field to satisfy it.
- [ ] **Step 2: `nav()` becomes `A_U + Σ navLP(id)`** — the singleton term goes with the singleton. The disjointness argument that justified summing two books is no longer needed; delete it rather than leaving it describing an addition that no longer happens.
- [ ] **Step 3: Build and run the full suite.** Anything still referencing a deleted member is a Task 1 miss.
- [ ] **Step 4: Confirm nothing lost coverage** — state per deleted test what replaced it.
- [ ] **Step 5: Commit** — `refactor: delete the single-currency surface`

---

### Task 4: `navL()` books the L-book, and only the L-book

**Files:** Modify `src/MetaVifi.sol`, `src/MetaVifiFloatStrategy.sol`

**Interfaces:** Produces `function navL() public view returns (uint256)`; `nav()` is renamed, not kept as an alias.

- [ ] **Step 1: Write the failing test**

```solidity
/// @dev Genesis converts X_R of float into three claims — the position, the Z_F parked on
/// the core, and the W_F handed to the Issuer. The vault owns the first two: Z_F is fiat
/// nobody else has a claim on, funded by the same provision. W_F is the Issuer's G-book
/// leg and is not vault equity. So navL() must fall by exactly V_F(W_F), no more.
function test_navL_falls_byTheIssuerLegAlone() public {
    uint256 before = meta.navL();
    bytes32 id = _createNgn();
    GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION_WAD, meta.currency(id).genesisOr, PREMIUM, BUFFER);
    uint256 issuerLeg = Math.mulDiv(g.wF, 1e18, meta.dMark(id)) / 1e12;
    assertApproxEqAbs(before - meta.navL(), issuerLeg, 2, "navL falls by V_F(W_F) and nothing else");
}
```

- [ ] **Step 2: Run and watch it fail.** Before the `Z_F` term it falls by `V_F(Z_F) + V_F(W_F)`.
- [ ] **Step 3: Implement both parked terms.** `V_F(zF) = zF/D` and `V_R(zR) = zR·ρ/D`, per currency.

**Track both as ledger quantities, never as balances.** `c.ft.balanceOf(address(this))` is donation-manipulable — anyone could inflate the vault's reported assets by sending FT to the core — and this codebase marks positions from the ledger for exactly that reason. Record `zF` and `zR` on the registry entry; genesis sets `zF = g.zF` and `zR = 0`.

**Mark `Z_R` at `ρ/D`, never at par.** A parked R cannot be exercised alone — it needs commensurate fiat at `P_R`, and the pair realizes par exactly: `V_R(z) + V_F(z·P_R) = z·ρ/D + z·P_R/D = z`. Booking `Z_R` at par would double-count against `Z_F`.

Add a NatSpec note that **whatever moves either parked book must move its ledger**, or the mark goes stale. Task 2 is the first thing that does.

- [ ] **Step 4: Rename `nav()` → `navL()`** and point `MetaVifiFloatStrategy._harvestAndReport` at it. The name is the point: a reader must not have to discover which book it means.
- [ ] **Step 5: Prove the term is load-bearing.** Delete the `Z_F` term, confirm the Step 1 test fails by exactly `V_F(Z_F)`, restore.
- [ ] **Step 6: Full suite. Commit** — `feat: navL books the L-book, and the L-book alone`

---

### Task 5: Mint the vpAMM position through PositionManager

**Files:** Modify `src/MetaVifi.sol`, `src/Addresses.sol` (only if the Permit2 route is taken)

**Interfaces:** `MetaVifi.Currency` gains `uint256 tokenId`.

- [ ] **Step 1: Write the failing test** — after `createCurrency`, `PositionManager.ownerOf(tokenId) == address(meta)`, and the position holds the same liquidity the direct path produced.
- [ ] **Step 2: Run and watch it fail.**
- [ ] **Step 3: Implement.** Encode `MINT_POSITION` plus settlement through `modifyLiquidities`. Per the verified facts above, **prefer transferring FT/RT to `PositionManager` and settling with `payerIsUser = false`** over the Permit2 allowance dance; if you take Permit2 instead, justify it and add the address to `Addresses.sol` with its evidence.

Record the `tokenId` in the registry entry. The mint's `amount0Max`/`amount1Max` are real slippage bounds — set them from the genesis amounts rather than `type(uint256).max`, and say what you chose.

- [ ] **Step 4: Full suite.**
- [ ] **Step 5: Prove ownership is asserted, not assumed.** Mint to `address(0xdead)` instead, confirm the ownership test fails, restore.
- [ ] **Step 6: Commit** — `feat: the vpAMM position is minted through PositionManager`

---

### Task 6: Read the position through its token, and retire the direct path

**Files:** Modify `src/MetaVifi.sol`

- [ ] **Step 1: Point `navLP(id)` at the `tokenId`** rather than `poolManager.getPositionInfo(pid, address(this), …)`. The mark itself — Definition 4, both legs over one `D` — does not change; only where the liquidity is read from does.
- [ ] **Step 2: Assert the two agree.** Before deleting anything, add a test that the tokenId-derived liquidity equals what the direct read returns for the same position. That equality is the migration's whole safety argument, so it should be asserted once rather than assumed.
- [ ] **Step 3: Delete `unlockCallback` and `_settle` if nothing else reaches them.** Check rather than assume — and if something does, say what. **This is the offsetting saving that makes D21a's cost defensible; measure it and report the line delta.**
- [ ] **Step 4: Full suite. Commit** — `refactor: the position is read through its token, not the manager`

---

### Task 7: Record what changed

**Files:** Modify `DESIGN-custody.md`, `DESIGN.md`

- [ ] **Step 1: Record D26a, D26b and D21a** in the decision table, with D21a stating plainly that the migration was a cost the user accepted after being shown the comparison.
- [ ] **Step 2: Update the milestone table** — M2b's row is now the singleton retirement and the nav correction as well as the position custody.
- [ ] **Step 3: Recount the owned surface** using `DESIGN.md`'s own rule (`find src -name '*.sol'`; raw is every line, code drops comments and blanks). The last count was 1,910 / 946. Report the real number, and **re-derive the ~1,200 comparable-scope figure alongside it** rather than leaving a ratio computed against a stale denominator. If the reduction is no longer ~5x, say the real number.
- [ ] **Step 4: Commit** — `docs: record the custody migration and recount`

## Self-review notes

- Tasks 1 and 2 are the F1 pattern from a previous plan, split safely: the migration lands first with `src/` untouched, so no window exists where a suite is green only because it still measures a deleted surface.
- Task 3 changes what `nav()` means and Task 5 changes where it reads from; they are separated so a valuation change and a custody change never land in one commit.
- `GenesisMath` is untouched by all six tasks.
- Task order is load-bearing and was corrected in the pre-flight scan. `split` reads `ft`/`rt`, so it must become currency-scoped (Task 2) **before** those fields are deleted (Task 3). And `navL` (Task 4) follows both, so `V_R(Z_R)` is marked only once something can actually move it — at genesis `Z_R` is the **v4 settlement dust**, not zero: the full-range mint leaves ~21,854 wei
  of RT and 4 wei of FT unpooled, and booking that as `Z_R`/`Z_F` is what makes `S_R = X_R + Z_R`
  exactly true rather than approximately. Prop 7(i)'s `Z_R = 0` is the ideal construction and does
  not model v4 rounding.
- Open item carried from M2a: `SsammMath` reverts `DidNotConverge` at extreme skew, so the future router must treat an unpriceable quote as no route.
