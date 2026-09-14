# createCurrency Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the POC's hardcoded genesis with a parameterised, canon-derived `createCurrency` over a currency registry, seeding the vpAMM at `ρ = I_R` as CM §5.8 Definition 10 requires.

**Architecture:** `GenesisMath` implements Definition 10 as pure arithmetic, tested against canon's own worked example without a fork. `ViFiFactory` does construction — deploy `FT`/`RT`, create both pools, price them — then calls `MetaVifi`, which keeps custody, the float, and the registry. The single-currency surface is added alongside first and deleted last, so every task leaves a green tree.

**Tech Stack:** Solidity 0.8.30, Foundry, Uniswap v4, Curve stableswap-ng, Yearn v3, OpenZeppelin.

**Spec:** `DESIGN-createCurrency.md` — decisions D13–D18. Read it before Task 1. `DESIGN.md` records what milestone 1 built and what this amends.

## Global Constraints

- Solidity pinned `0.8.30`; SPDX MIT on line 1 of every file.
- Fork tests pinned to `Addresses.FORK_BLOCK` (50753601); pure tests must not fork.
- `forge fmt` clean; Conventional Commits, **scopeless** — `poc` is not an allowed scope.
- Styling per `DESIGN.md`'s Conventions, not the root `AGENTS.md`: no banners, no central `Errors.sol`, no storage-base split. Errors declared on the contract that reverts with them.
- State-setting convention: configuration pointers are deployer-gated and once-only; the float pair is gated on the bound strategy; `split` and `unlockCallback` are open to their respective callers.
- Run fork tests with `RPC_BASE=https://mainnet.base.org` inline; it is rate-limited, so use `--match-contract`.
- **Do not push.**
- `ι = 0.1`, `A^ss = 100`, `f^ss = 0` — fixed (D17).

---

## File Structure

| File | Responsibility |
|---|---|
| `src/GenesisMath.sol` | **New.** Definition 10 as pure functions plus both canon refusals. No storage, no external calls |
| `src/MetaVifi.sol` | Renamed from `Core.sol`. Custody, float, registry, `nav()`. Gains `registerCurrency`, loses the construction entry points |
| `src/ViFiFactory.sol` | **New.** `createCurrency` / `seedCurrency`. Deploys tokens, creates and prices both pools, calls `MetaVifi` |
| `src/MetaVifiFloatStrategy.sol` | Renamed from `CoreFloatStrategy.sol` |
| `test/GenesisMath.t.sol` | **New.** Canon Example 5, both variants, plus the refusals. Pure — no fork |
| `test/Factory.t.sol` | **New.** `createCurrency` / `seedCurrency` on a fork |
| `test/Genesis.t.sol` | Rewritten onto the factory path; invariant I corrected |
| `test/{Split,Float,FloatStrategy,Tokens}.t.sol` | Migrated to the registry surface |

---

### Task 1: Rename Core to MetaVifi

Pure rename, no behaviour change. It lands alone because a rename mixed with a redesign is unreviewable.

**Files:**
- Rename: `src/Core.sol` → `src/MetaVifi.sol`, `src/CoreFloatStrategy.sol` → `src/MetaVifiFloatStrategy.sol`
- Modify: `src/FT.sol`, `src/RT.sol` (5 refs each), `test/Split.t.sol` (4), `test/Tokens.t.sol` (8), `test/Float.t.sol` (19), `test/Genesis.t.sol` (36), `test/FloatStrategy.t.sol` (9), `test/TokenizedStrategyBootstrap.sol` (1)

**Interfaces:**
- Produces: `MetaVifi` and `MetaVifiFloatStrategy` with every member unchanged in name and signature.

- [ ] **Step 1: Rename the files and every reference**

`git mv` both files, then replace the identifiers. `FT`/`RT` refer to the core in NatSpec and in their `NotCore` error — rename the error to `NotMetaVifi` and update `Tokens.t.sol`'s `expectRevert` selectors to match.

- [ ] **Step 2: Verify nothing but names changed**

```bash
forge build && forge fmt --check
git diff --stat   # expect only renames + identifier substitutions
```

- [ ] **Step 3: Run the full suite**

```bash
RPC_BASE=https://mainnet.base.org forge test
```
Expected: **55/55 pass.** A rename that changes a test count has changed behaviour — stop and find out why.

- [ ] **Step 4: Commit**

```bash
git commit -am "refactor: rename Core to MetaVifi and its float strategy to match"
```

---

### Task 2: GenesisMath — Definition 10, pure

*Implements D13 (pricing and feasibility, no ledger) and D17's fixed `ι`.*

**Files:**
- Create: `src/GenesisMath.sol`
- Test: `test/GenesisMath.t.sol`

**Interfaces:**
- Produces:
  - `struct Genesis { uint256 xR; uint256 f0; uint256 yF; uint256 wF; uint256 zF; uint256 cU; }` — all WAD
  - `function construct(uint256 provisionWad, uint256 oR, uint256 iR, uint256 zeta) internal pure returns (Genesis memory)`
  - `error ZeroPremium()` and `error Infeasible(uint256 fmr, uint256 ceiling)`
  - `uint256 internal constant IOTA = 0.1e18`

- [ ] **Step 1: Write the failing test from canon's worked example**

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {GenesisMath} from "src/GenesisMath.sol";

/// @notice CM section 5.8 Example 5 is the acceptance test: canon states the expected
/// construction, so this suite checks our arithmetic against the document that defines it.
/// Pure — no fork, no RPC.
contract GenesisMathTest is Test {
    uint256 constant D = 100e18;   // provision
    uint256 constant OR = 18e18;   // official rate
    uint256 constant IR = 10e18;   // declared parallel premium; FMR = 28

    function test_example5_s0() public pure {
        GenesisMath.Genesis memory g = GenesisMath.construct(D, OR, IR, 0);
        assertEq(g.xR, 100e18, "X_R");
        assertEq(g.f0, 1800e18, "F_0");
        assertEq(g.yF, 1000e18, "Y_F");
        assertEq(g.wF, 280e18, "W_F");
        assertEq(g.zF, 520e18, "Z_F");
        assertEq(g.cU, 0, "C_U");
        // k = X_R * Y_F = 1e5 in canon's units
        assertEq(g.xR * g.yF / 1e18 / 1e18, 100_000, "k");
    }

    /// @dev Canon's coverage identity: every marked leg sums to exactly S_R.
    /// D = P_R + rho = O_R + I_R = 28; V_R(X_R) = X_R*rho/D, V_F(x) = x/D.
    function test_example5_coverageIdentityHoldsExactly() public pure {
        GenesisMath.Genesis memory g = GenesisMath.construct(D, OR, IR, 0);
        uint256 dMark = OR + IR;
        uint256 vR = g.xR * IR / dMark;               // rho = I_R
        uint256 covered = vR + (g.yF + g.zF + g.wF) * 1e18 / dMark;
        assertEq(covered, g.xR, "coverage must equal S_R exactly");
    }

    function test_example5_s2_bufferMovesValueWithoutChangingTheIssuerLeg() public pure {
        GenesisMath.Genesis memory g = GenesisMath.construct(D, OR, IR, 0.05e18);
        assertEq(g.xR, 95e18, "X_R scales with (1-zeta)");
        assertEq(g.yF, 950e18, "Y_F");
        assertEq(g.wF, 280e18, "W_F is invariant in zeta");
        assertEq(g.zF, 480e18, "Z_F");
        assertEq(g.cU, 5e18, "C_U");
    }

    function test_construct_revertsOnZeroPremium() public {
        vm.expectRevert(GenesisMath.ZeroPremium.selector);
        this.constructExternal(D, OR, 0, 0);
    }

    /// @dev Proposition 7(iii): Z_F >= 0 iff FMR <= 2*O_R*(1-zeta)/(1-zeta+iota).
    /// At zeta=0 that ceiling is 2*18/1.1 = 32.727..., so I_R = 20 (FMR = 38) must refuse.
    function test_construct_refusesAnInfeasiblePremium() public {
        vm.expectRevert();
        this.constructExternal(D, OR, 20e18, 0);
    }

    function constructExternal(uint256 p, uint256 o, uint256 i, uint256 z)
        external pure returns (GenesisMath.Genesis memory)
    { return GenesisMath.construct(p, o, i, z); }
}
```

- [ ] **Step 2: Run it and watch it fail**

```bash
forge test --match-contract GenesisMathTest -vv
```
Expected: FAIL — `src/GenesisMath.sol` does not exist. No RPC needed.

- [ ] **Step 3: Implement**

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Genesis as CM section 5.8 Definition 10 defines it, as pure arithmetic.
/// @dev The seeding rule that matters is `Y_F = I_R * X_R`: the pool opens at the
/// PARALLEL price, not at O_R. Milestone 1 seeded at O_R, which implied a premium equal
/// to the official rate and an infeasible Z_F — see DESIGN-createCurrency.md.
library GenesisMath {
    uint256 internal constant WAD = 1e18;

    /// @dev Canon's canonical Issuer share: the 90/10 provision split.
    uint256 internal constant IOTA = 0.1e18;

    /// @dev Errata E-10: a zero premium seeds Y_F = 0 and the pool cannot quote.
    error ZeroPremium();

    /// @dev Proposition 7(iii). Canon: a premium this large is "a currency genesis
    /// rightly refuses".
    error Infeasible(uint256 fmr, uint256 ceiling);

    struct Genesis {
        uint256 xR; // X_R = S_R, all seeded (Z_R = 0)
        uint256 f0; // F_0, the whole fiat mint
        uint256 yF; // Y_F, the pool leg
        uint256 wF; // W_F, the Issuer obligation
        uint256 zF; // Z_F, parked
        uint256 cU; // C_U, the buffer
    }

    function construct(uint256 provisionWad, uint256 oR, uint256 iR, uint256 zeta)
        internal
        pure
        returns (Genesis memory g)
    {
        if (iR == 0) revert ZeroPremium();

        uint256 oneMinusZeta = WAD - zeta;
        g.xR = Math.mulDiv(oneMinusZeta, provisionWad, WAD);
        g.f0 = Math.mulDiv(g.xR, oR, WAD);
        g.yF = Math.mulDiv(iR, g.xR, WAD);
        g.wF = Math.mulDiv(Math.mulDiv(IOTA, provisionWad, WAD), oR + iR, WAD);
        g.cU = Math.mulDiv(zeta, provisionWad, WAD);

        // Z_F >= 0 is Proposition 7(iii) stated directly, with no division.
        uint256 claims = g.yF + g.wF;
        if (claims > g.f0) {
            revert Infeasible(oR + iR, Math.mulDiv(2 * oR, oneMinusZeta, oneMinusZeta + IOTA));
        }
        g.zF = g.f0 - claims;
    }
}
```

- [ ] **Step 4: Run and confirm green**

```bash
forge test --match-contract GenesisMathTest -vv
```
Expected: 5 PASS. If the coverage identity is off by more than zero, the marks are wrong — do not widen the assertion, report it.

- [ ] **Step 5: Commit**

```bash
git add src/GenesisMath.sol test/GenesisMath.t.sol
git commit -m "feat: Definition 10 as pure arithmetic, checked against canon's example"
```

---

### Task 3: The currency registry on MetaVifi

*Implements D14 (registry) and D16's `MetaVifi` half (custody stays here).*

Added **alongside** the single-currency fields, which stay until Task 8, so the tree stays green.

**Files:**
- Modify: `src/MetaVifi.sol`
- Test: `test/Registry.t.sol` (create)

**Interfaces:**
- Consumes: nothing from Task 2.
- Produces, on `MetaVifi`:
  - `struct Currency { FT ft; RT rt; IRateSource rateSource; PoolKey vpammKey; bool ftIsCurrency0; address ssammPool; address rwaFiat; address issuer; uint256 provision; uint256 premium; uint256 buffer; }`
  - `mapping(bytes32 => Currency) internal currencies;` and `bytes32[] public currencyIds;`
  - `function currency(bytes32 id) external view returns (Currency memory)`
  - the id-taking views that read a registry entry, alongside today's single-currency ones:
    `pR(bytes32 id)` = `mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply())`,
    `rho(bytes32 id)`, `dMark(bytes32 id)` = `pR(id) + rho(id)`, `oR(bytes32 id)`.
    `navLP(bytes32 id)` arrives in Task 6 with the enumeration
  - `address public factory;` with `function setFactory(address) external` — deployer-gated, once-only, zero-rejecting
  - `error NotFactory(); error FactoryAlreadySet(); error ZeroFactory(); error UnknownCurrency(bytes32 id);`
  - `modifier onlyFactory()`

- [ ] **Step 1: Write the failing guard tests**

Mirror `test/Float.t.sol`'s `setFloatStrategy` tests exactly — they are the house pattern for a once-only deployer-gated pointer: a non-deployer call reverts `NotDeployer`, a second call reverts `FactoryAlreadySet`, a zero address reverts `ZeroFactory`, and a non-factory caller of a factory-gated function reverts `NotFactory`.

- [ ] **Step 2: Run and watch them fail**

```bash
RPC_BASE=https://mainnet.base.org forge test --match-contract RegistryTest -vv
```
Expected: FAIL — `setFactory` undefined.

- [ ] **Step 3: Implement the registry and the binding**

Add the struct, the mapping, the `currencyIds` array, the `factory` pointer with its three guards, and `currency(id)` reverting `UnknownCurrency` for an unregistered id. Do not touch the existing single-currency members.

- [ ] **Step 4: Run the guard tests and the full suite**

```bash
RPC_BASE=https://mainnet.base.org forge test
```
Expected: the new guard tests pass and the pre-existing 55 still pass — this task is purely additive.

- [ ] **Step 5: Commit**

```bash
git add src/MetaVifi.sol test/Registry.t.sol
git commit -m "feat: the currency registry and the factory binding"
```

---

### Task 4: ViFiFactory.createCurrency

*Implements D15's protocol-side call and D16's factory half; enforces D13's refusals.*

**Files:**
- Create: `src/ViFiFactory.sol`
- Test: `test/Factory.t.sol`

**Interfaces:**
- Consumes: `GenesisMath.construct` (Task 2); `MetaVifi.currencies`, `setFactory`, `onlyFactory` (Task 3); `maxDraw()`/`aU` (existing).
- Produces:
  - `struct CurrencyParams { string name; string symbol; address rwaFiat; address rateSource; address issuer; uint256 provision; uint256 premium; uint256 buffer; uint256 ssammA; uint256 ssammFee; uint24 vpammFee; int24 vpammTickSpacing; }`
  - `function createCurrency(CurrencyParams calldata p) external returns (bytes32 id)`
  - On `MetaVifi`: `function registerCurrency(bytes32 id, Currency memory c, GenesisMath.Genesis memory g) external onlyFactory`

- [ ] **Step 1: Write the failing fork test**

Assert the canon properties the construction must produce, each of which can fail:

```solidity
function test_createCurrency_opensTheVpammAtTheParallelPrice() public {
    bytes32 id = _createNgn();                       // I_R = 5% of O_R, zeta = 0.5
    assertApproxEqRel(meta.rho(id), PREMIUM, 1e15, "rho == I_R, not O_R");
    assertApproxEqRel(meta.pR(id), meta.oR(id), 1e15, "P_R == O_R from the token supplies");
    assertApproxEqRel(meta.dMark(id), meta.oR(id) + PREMIUM, 1e15, "D == FMR");
}

function test_createCurrency_sendsTheIssuerLegAndParksTheRest() public {
    bytes32 id = _createNgn();
    GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION_WAD, meta.oR(id), PREMIUM, BUFFER);
    assertEq(meta.currency(id).ft.balanceOf(ISSUER), g.wF, "W_F to the Issuer");
    assertEq(meta.currency(id).ft.balanceOf(address(meta)), g.zF, "Z_F parked on the core");
}

function test_createCurrency_refusesAnInfeasiblePremium() public {
    vm.expectRevert();     // GenesisMath.Infeasible
    _create(PROVISION, 20e18 * ORACLE_SCALE, 0);
}
```

- [ ] **Step 2: Run and watch it fail**

```bash
RPC_BASE=https://mainnet.base.org forge test --match-contract FactoryTest -vv
```
Expected: FAIL — `src/ViFiFactory.sol` does not exist.

- [ ] **Step 3: Implement `createCurrency`**

Order matters, and the price is the whole point of the task:

1. `GenesisMath.construct(...)` — reverts before anything is deployed
2. deploy `FT`/`RT` with minting gated to `MetaVifi`
3. `ICurveNGFactory.deploy_plain_pool([ft, rwaFiat], ssammA, ssammFee)`
4. order the v4 currencies by address, discovering `ftIsCurrency0` rather than assuming it, and `PoolManager.initialize` at the sqrt price implied by **`ρ = premium`** — not `oR`
5. `MetaVifi.registerCurrency(id, c, g)`

`MetaVifi.registerCurrency` draws `(1-ζ)·Δ^gen_U` of USDC from the float (`aU -= …`), mints `g.f0` of FT and `g.xR` of RT, mints the full-range position **owned by `MetaVifi`** with `(g.xR, g.yF)`, transfers `g.wF` FT to the issuer, and leaves `g.zF` FT on itself. It pushes `id` to `currencyIds`.

The sqrt-price helper moves off `oR` — reuse today's `_sqrtPriceX96FromOr` shape but take the rate as an argument:

```solidity
function _sqrtPriceX96(uint256 rate, bool ftIsCurrency0) internal pure returns (uint160) {
    uint256 ratioX192 = ftIsCurrency0 ? Math.mulDiv(1e18, Q192, rate) : Math.mulDiv(rate, Q192, 1e18);
    return uint160(Math.sqrt(ratioX192));
}
```

- [ ] **Step 4: Run and confirm green**

```bash
RPC_BASE=https://mainnet.base.org forge test --match-contract FactoryTest -vv
```

- [ ] **Step 5: Prove the price assertion can fail**

Mutate the initialise call to pass `oR` instead of `premium`, run `test_createCurrency_opensTheVpammAtTheParallelPrice`, confirm it fails, restore, confirm green. Record the output — this is the assertion the whole redesign exists to make true.

- [ ] **Step 6: Commit**

```bash
git add src/ViFiFactory.sol src/MetaVifi.sol test/Factory.t.sol
git commit -m "feat: createCurrency, seeding the vpAMM at the parallel price"
```

---

### Task 5: ViFiFactory.seedCurrency

*Implements D15's Issuer-side call.*

**Files:**
- Modify: `src/ViFiFactory.sol`, `test/Factory.t.sol`

**Interfaces:**
- Produces: `function seedCurrency(bytes32 id) external` — callable only by the currency's recorded `issuer`; `error NotIssuer();`

- [ ] **Step 1: Write the failing test**

```solidity
/// @dev CM section 5.7: "the Issuer's 10% leg seeds the SSAMM — their genesis W_F paired
/// 1:1 with their rwaFiat". S_G > 0 from birth is what closes the first-depositor
/// inflation surface, so it is asserted as the Issuer's LP *balance*.
function test_seedCurrency_givesTheIssuerGenesisGuarantorShares() public {
    bytes32 id = _createNgn();
    uint256 wF = meta.currency(id).ft.balanceOf(ISSUER);
    deal(Addresses.CNGN, ISSUER, wF / 1e12, true);

    vm.startPrank(ISSUER);
    meta.currency(id).ft.approve(meta.currency(id).ssammPool, wF);
    IERC20(Addresses.CNGN).approve(meta.currency(id).ssammPool, wF / 1e12);
    factory.seedCurrency(id);
    vm.stopPrank();

    uint256 sG = ICurvePool(meta.currency(id).ssammPool).balanceOf(ISSUER);
    assertGt(sG, 0, "S_G > 0 from birth");
    // value parity of the pool's own custodied balances; 1e12 is Curve's rate_multiplier
    // normalisation for a 6dp coin against an 18dp one.
    address pool = meta.currency(id).ssammPool;
    assertApproxEqAbs(
        IERC20(Addresses.CNGN).balanceOf(pool) * 1e12,
        meta.currency(id).ft.balanceOf(pool),
        1e12,
        "the book opens at value parity"
    );
}

function test_seedCurrency_revertsForAnyoneButTheIssuer() public {
    bytes32 id = _createNgn();
    vm.expectRevert(ViFiFactory.NotIssuer.selector);
    factory.seedCurrency(id);
}
```

- [ ] **Step 2: Run and watch it fail**

Expected: FAIL — `seedCurrency` undefined.

- [ ] **Step 3: Implement**

Read `W_F` by deriving it from the stored params (`GenesisMath.construct` with the recorded `provision`, `premium`, `buffer` and the live `oR`) rather than storing it — D13 keeps the ledger out. Pull the Issuer's FT and `W_F / 1e12` of rwaFiat, `add_liquidity([wF, wF/1e12], 0)`, and leave the LP tokens with the Issuer.

- [ ] **Step 4: Run and confirm green**
- [ ] **Step 5: Commit**

```bash
git commit -am "feat: seedCurrency, the Issuer's genesis Guarantor leg"
```

---

### Task 6: nav() enumerates the registry

**Files:**
- Modify: `src/MetaVifi.sol`, `src/MetaVifiFloatStrategy.sol`
- Test: `test/Factory.t.sol`

**Interfaces:**
- Produces: `function navLP(bytes32 id) public view returns (uint256)`, and `nav()` returning `aU + Σ navLP(id)` over `currencyIds`.

- [ ] **Step 1: Write the failing test** — register two currencies and assert `nav()` equals `aU` plus both `navLP`s, and that it changes when either does. A single-currency assertion cannot distinguish a sum from a return of the first element.
- [ ] **Step 2: Run and watch it fail.**
- [ ] **Step 3: Implement** — `navLP` takes an id and reads that currency's `vpammKey`; `nav()` loops `currencyIds`. Note in NatSpec that this is `Valuations.nav`'s shape and carries protocol#37's unbounded-enumeration question.
- [ ] **Step 4: Run the full suite.** The float strategy's `_harvestAndReport` already calls `core.nav()`; confirm it still reports correctly with one currency.
- [ ] **Step 5: Commit** — `feat: nav() enumerates the currency registry`

---

### Task 7: Migrate the suites and correct invariant I

**Files:**
- Modify: `test/Genesis.t.sol` (rewritten), `test/Split.t.sol`, `test/Float.t.sol`, `test/FloatStrategy.t.sol`

- [ ] **Step 1: Rewrite `Genesis.t.sol`'s sequence** onto two factory calls plus the vault steps, replacing `openVpammPool`/`seedVpamm`/`openSsammPool`.
- [ ] **Step 2: Correct invariant I.** It currently asserts `rho ≈ oR` under the label "P_R = O_R" — the canon conflict. It becomes two assertions that can each fail:

```solidity
assertApproxEqRel(meta.rho(id), PREMIUM, 1e15, "I(a): rho == I_R, the parallel premium");
assertApproxEqRel(meta.pR(id), meta.oR(id), 1e15, "I(b): P_R == O_R from the token supplies");
```

- [ ] **Step 3: Migrate the other three suites** to the id-taking surface.
- [ ] **Step 4: Run the full suite.**
- [ ] **Step 5: Prove invariant I(a) can fail** — mutate the factory to initialise at `oR`, confirm I(a) fails, restore.
- [ ] **Step 6: Commit** — `test: migrate the suites to the registry and correct invariant I`

---

### Task 8: Delete the single-currency surface

**Files:**
- Modify: `src/MetaVifi.sol`

- [ ] **Step 1: Delete** `openSsammPool`, `openVpammPool`, `seedVpamm`, the `ft`/`rt`/`rateSource`/`vpammKey`/`ftIsCurrency0`/`ssammPool`/`ssammPoolOpened` members, their guards, and the guard-tests that covered them.
- [ ] **Step 2: Build and run the full suite.** Anything still referencing a deleted member is a migration Task 7 missed.
- [ ] **Step 3: Confirm nothing lost coverage** — the deleted guard-tests covered constructions that no longer exist; the factory's own guard tests replace them. State in the commit message which tests went and what replaced each.
- [ ] **Step 4: Commit** — `refactor: delete the single-currency surface`

---

### Task 9: Amend the documentation

**Files:**
- Modify: `DESIGN.md`

- [ ] **Step 1: Amend the decision table** — D4, D9 and the genesis sequence now describe `createCurrency`; add D13–D18 from `DESIGN-createCurrency.md`.
- [ ] **Step 2: Rewrite the genesis sequence** as the factory path, including the `setFactory` binding.
- [ ] **Step 3: Correct the invariant table** — invariant I becomes two rows, and say which invariants constrain the contract versus the harness, as the existing table already does for II and IV.
- [ ] **Step 4: Remeasure the owned surface.** The current 638/348 is stale the moment `GenesisMath` and `ViFiFactory` land. Recount with the document's own stated rule and update the thesis arithmetic, including the ~1,200 comparable-scope figure.
- [ ] **Step 5: Commit** — `docs: record the canon-derived genesis`
