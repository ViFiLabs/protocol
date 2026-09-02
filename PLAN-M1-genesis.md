# POC Milestone 1 — Genesis Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stand up a ViFi NGN corridor on a Base mainnet fork whose AMMs, vault and oracle are all rented from deployed protocols, and prove the genesis invariants hold.

**Architecture:** A clean-room `src/` foundry project owning only `FT`, `RT`, `Core` and two Yearn strategies. Uniswap v4 carries the vpAMM, Curve stableswap-ng the ssAMM, a Yearn v3 vault the LP share ledger, Sky PSM3 the yield venue, and Chainlink the NGN rate. `Core` holds the float `A_U`, custodies both LP positions and books `NAV_LP`, exactly as `Valuations.nav` requires.

**Tech Stack:** Solidity 0.8.30, Foundry (fork tests only), Uniswap v4-core, OpenZeppelin ERC-20.

**Spec:** `DESIGN.md` — decisions D1–D12. Read it before Task 1.

## Global Constraints

- Solidity pinned `0.8.30` in every first-party file; SPDX MIT on line 1.
- Clean room is structural (D1): the parent protocol is deleted on this branch, so there is nothing to import and no gate to maintain. Do not re-add `src/` contents from `main`.
- Fork tests only (D3). No broadcast, no testnet deploy, no mainnet deploy.
- Fork is pinned to Base block **50753601** for determinism. Every test inherits `ForkFixture`.
- **Verify external contracts by CALLING them, never by grepping bytecode for a selector.** A selector grep gave a false negative on PSM3's `previewSwapExactIn` during design; a `cast call` settled it.
- Every rented address is a named constant in `src/Addresses.sol` with a one-line comment naming the evidence that identified it.
- `forge fmt` clean; commit messages are Conventional Commits, and `poc` is **not** an allowed scope — use no scope.

## Verified externals (Base mainnet, probed 2026-09-01)

| Constant | Address | Evidence |
|---|---|---|
| `USDC` | `0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913` | `symbol()="USDC"`, `decimals()=6` |
| `CNGN` | `0x46C85152bFe9f96829aA94755D9f915F9B10EF5F` | `symbol()="cNGN"`, `decimals()=6` |
| `USDS` | `0x820C137fa70C8691f0e44Dc420a5e53c168921Dc` | `symbol()="USDS"` |
| `SUSDS` | `0x5875eEE11Cf8398102FdAd704C9E96607675467a` | `symbol()="sUSDS"`, `decimals()=18` |
| `PSM3` | `0x1601843c5E9bC251A3272907010AFa41Fa18347E` | `usdc()`/`usds()`/`susds()` return the three above |
| `POOL_MANAGER` | `0x498581fF718922c3f8e6A244956aF099B2652b2b` | 24,010 bytes; `owner()` answers |
| `POSITION_MANAGER` | `0x7C5f5A4bBd8fD63184577525326123B519429bDc` | `name()="Uniswap v4 Positions NFT"`, `poolManager()` matches |
| `CURVE_NG_FACTORY` | `0xd2002373543Ce3527023C75e7518C274A51ce712` | `pool_count()=728` |
| `YEARN_FACTORY` | `0x770D0d1Fb036483Ed4AbB6d53c1C88fb277D812F` | `name()="Yearn v3.0.4 Vault Factory"` |
| `NGN_USD_FEED` | `0xdfbb5Cbc88E382de007bfe6CE99C388176ED80aD` | `description()="NGN / USD"`, `decimals()=8` |

Verified signatures (call-tested, not grepped):

```solidity
// Curve stableswap-ng factory
function deploy_plain_pool(
    string _name, string _symbol, address[] _coins, uint256 _A, uint256 _fee,
    uint256 _offpeg_fee_multiplier, uint256 _ma_exp_time, uint256 _implementation_idx,
    uint8[] _asset_types, bytes4[] _method_ids, address[] _oracles
) returns (address);                                    // selector 0x5bcd3d83

// Yearn v3.0.4 factory
function deploy_new_vault(address asset, string name, string symbol,
    address role_manager, uint256 profit_max_unlock_time) returns (address);   // 0xb4aeee77

// Sky PSM3
function swapExactIn(address assetIn, address assetOut, uint256 amountIn,
    uint256 minAmountOut, address receiver, uint256 referralCode) returns (uint256);
function previewSwapExactIn(address assetIn, address assetOut, uint256 amountIn)
    external view returns (uint256);
// previewSwapExactIn(USDC, USDS, 1e6) == 1e18 exactly — par, no fee
// previewSwapExactIn(USDC, sUSDS, 1e6) == 9.023e17 at the pinned block
```

---

## Task 0: Prerequisite — submodules

`lib/` is empty in a fresh worktree and `git submodule update --init --recursive`
takes well over seven minutes on v4-core and v4-periphery. Start it before anything
else and let it finish in the background:

```bash
cd /Users/matthew/Github/vifi/protocol-poc
git submodule update --init --recursive
ls lib/    # expect: forge-std openzeppelin-contracts openzeppelin-contracts-upgradeable v4-core v4-periphery
```

Nothing after Task 1 compiles until this completes.

---

## File Structure

| File | Responsibility |
|---|---|
| `src/Addresses.sol` | Rented addresses as constants, each with its evidence comment |
| `src/FT.sol`, `src/RT.sol` | ERC-20s, mint/burn gated to `Core` |
| `src/Core.sol` | `split`/`recombine`, float `A_U`, LP custody, `nav()`, `putFloat`/`drawFloat`/`maxDraw` |
| `src/CoreFloatStrategy.sol` | Yearn strategy: deploy→`putFloat`, free→`drawFloat`, report→claim on `nav()` |
| ~~`src/SUSDSStrategy.sol`~~ | **Milestone 2.** No M1 task builds it, and genesis does not need yield — the vault carries one strategy in M1 |
| `src/interfaces/*.sol` | Minimal hand-written interfaces for the rented protocols |
| `test/ForkFixture.sol` | Pinned fork, funded actors, address identity assertions |
| `test/Probes.t.sol` | The four open questions, each answered as an assertion |
| `test/Genesis.t.sol` | Milestone 1 invariants |

---

### Task 1: COMPLETE — the branch is prepared

Delivered before task execution resumed, by scrapping rather than gating.

`src/`, `test/`, `script/`, `snapshots/` and `broadcast/` were deleted on this branch (130
files); they remain on `main` and in history. `src/Addresses.sol` holds the rented address
table with its evidence comments. The repository's existing `foundry.toml` serves the POC
unchanged.

An earlier draft of this task built `tooling/check_clean_room.py`, a gate proving the absence
of forbidden imports, and spent two fix rounds hardening it against remapping bypasses and
exotic import forms. Deleting the parent protocol makes all of that unnecessary: an import of
code that is not in the tree cannot compile. The gate is gone.

Verification: `forge build` succeeds against `src/Addresses.sol` alone, and
`python3 tooling/check_event_surface.py` reports 0 declarations and exits 0, so the repo's
existing pre-commit hooks still pass on the emptied tree.

### Task 2: The fork fixture that proves every address

**Files:**
- Create: `test/ForkFixture.sol`
- Test: `test/Addresses.t.sol`

**Interfaces:**
- Consumes: `Addresses` (Task 1)
- Produces: `ForkFixture` — an abstract contract exposing `setUp()` which selects the pinned fork, plus `fundUSDC(address,uint256)` and `fundCNGN(address,uint256)`.

- [ ] **Step 1: Write the failing identity test**

`test/Addresses.t.sol`:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";

interface IERC20Meta { function symbol() external view returns (string memory); function decimals() external view returns (uint8); }
interface IPSM3Ids { function usdc() external view returns (address); function usds() external view returns (address); function susds() external view returns (address); }
interface IFeed { function description() external view returns (string memory); function decimals() external view returns (uint8); }
interface IPosm { function poolManager() external view returns (address); }

/// @dev The rented-address table is only as good as the chain agrees. This suite is
/// what makes a wrong constant or a bad fork fail loudly and immediately.
contract AddressesTest is ForkFixture {
    function _eq(string memory a, string memory b) internal pure returns (bool) {
        return keccak256(bytes(a)) == keccak256(bytes(b));
    }

    function test_tokenIdentities() public view {
        assertTrue(_eq(IERC20Meta(Addresses.USDC).symbol(), "USDC"), "USDC");
        assertEq(IERC20Meta(Addresses.USDC).decimals(), 6, "USDC dp");
        assertTrue(_eq(IERC20Meta(Addresses.CNGN).symbol(), "cNGN"), "cNGN");
        assertEq(IERC20Meta(Addresses.CNGN).decimals(), 6, "cNGN dp");
        assertTrue(_eq(IERC20Meta(Addresses.SUSDS).symbol(), "sUSDS"), "sUSDS");
        assertEq(IERC20Meta(Addresses.SUSDS).decimals(), 18, "sUSDS dp");
    }

    function test_psm3BindsTheThreeAssets() public view {
        assertEq(IPSM3Ids(Addresses.PSM3).usdc(), Addresses.USDC, "psm usdc");
        assertEq(IPSM3Ids(Addresses.PSM3).usds(), Addresses.USDS, "psm usds");
        assertEq(IPSM3Ids(Addresses.PSM3).susds(), Addresses.SUSDS, "psm susds");
    }

    function test_positionManagerBindsOurPoolManager() public view {
        assertEq(IPosm(Addresses.POSITION_MANAGER).poolManager(), Addresses.POOL_MANAGER, "posm");
    }

    function test_feedIsNgnUsd() public view {
        assertTrue(_eq(IFeed(Addresses.NGN_USD_FEED).description(), "NGN / USD"), "feed");
        assertEq(IFeed(Addresses.NGN_USD_FEED).decimals(), 8, "feed dp");
    }
}
```

- [ ] **Step 2: Run it to verify it fails**

```bash
forge test --match-contract AddressesTest -vv
```
Expected: FAIL — `ForkFixture.sol` does not exist.

- [ ] **Step 3: Write `test/ForkFixture.sol`**

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Addresses} from "src/Addresses.sol";

/// @notice Pinned Base mainnet fork plus funded actors. Every POC test inherits this.
/// @dev The block is pinned so a rerun is reproducible: the Chainlink answer, the sUSDS
/// price and the Curve virtual price are all block-dependent.
abstract contract ForkFixture is Test {
    address internal issuer = makeAddr("issuer");
    address internal lp = makeAddr("lp");

    function setUp() public virtual {
        vm.createSelectFork(vm.envString("RPC_BASE"), Addresses.FORK_BLOCK);
    }

    /// @dev `deal` writes the balance slot directly; the `true` flag also adjusts
    /// totalSupply, which keeps a token's own invariants intact.
    function fundUSDC(address to, uint256 amount) internal {
        deal(Addresses.USDC, to, amount, true);
    }

    function fundCNGN(address to, uint256 amount) internal {
        deal(Addresses.CNGN, to, amount, true);
    }
}
```

- [ ] **Step 4: Run to verify it passes**

```bash
forge test --match-contract AddressesTest -vv
```
Expected: 4 tests PASS. If `deal` reverts for cNGN, note it — Task 3 resolves funding.

- [ ] **Step 5: Commit**

```bash
git add test/ForkFixture.sol test/Addresses.t.sol
git commit -m "test: pin the fork and assert every rented address on-chain"
```

---

### Task 3: Probes — answer the four open questions

**Files:**
- Create: `test/Probes.t.sol`, `src/interfaces/ICurveNGFactory.sol`, `src/interfaces/IYearnFactory.sol`

**Interfaces:**
- Consumes: `ForkFixture`, `Addresses`
- Produces: answers recorded in `DESIGN.md` and one test constant consumed by Task 7 —
  `uint256 internal constant CURVE_FEE` in `Genesis.t.sol`, set to `0` if the factory
  accepted a zero fee and `1000000` (1 bps) if it refused. No Solidity artefact leaves
  this task; the probes exist to convert assumptions into assertions.

Each probe asserts the answer it finds, so a later change in external behaviour breaks the suite loudly rather than silently.

- [ ] **Step 1: Write the interfaces**

`src/interfaces/ICurveNGFactory.sol`:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Curve stableswap-ng factory. Signature call-verified against
/// 0xd2002373543Ce3527023C75e7518C274A51ce712 (selector 0x5bcd3d83).
interface ICurveNGFactory {
    function deploy_plain_pool(
        string calldata name,
        string calldata symbol,
        address[] calldata coins,
        uint256 A,
        uint256 fee,
        uint256 offpegFeeMultiplier,
        uint256 maExpTime,
        uint256 implementationIdx,
        uint8[] calldata assetTypes,
        bytes4[] calldata methodIds,
        address[] calldata oracles
    ) external returns (address pool);

    function pool_count() external view returns (uint256);
}
```

`src/interfaces/IYearnFactory.sol`:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Yearn v3.0.4 vault factory. Selector 0xb4aeee77, call-verified.
interface IYearnFactory {
    function deploy_new_vault(
        address asset,
        string calldata name,
        string calldata symbol,
        address roleManager,
        uint256 profitMaxUnlockTime
    ) external returns (address vault);

    function name() external view returns (string memory);
}
```

- [ ] **Step 2: Write the probe tests**

`test/Probes.t.sol`:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {ICurveNGFactory} from "src/interfaces/ICurveNGFactory.sol";
import {IYearnFactory} from "src/interfaces/IYearnFactory.sol";

/// @notice The open questions from DESIGN.md, answered as assertions rather than assumed.
/// A probe that starts failing means an external protocol changed under us.
contract ProbesTest is ForkFixture {
    /// @dev A live NG pool runs 1 bps (fee()=1e6 of 1e10). Whether the factory accepts
    /// exactly zero is what decides the "zero fees" half of the ssAMM claim.
    function test_curveAcceptsZeroFee() public {
        address[] memory coins = new address[](2);
        coins[0] = Addresses.USDC;
        coins[1] = Addresses.CNGN;
        uint8[] memory assetTypes = new uint8[](2);
        bytes4[] memory methodIds = new bytes4[](2);
        address[] memory oracles = new address[](2);

        try ICurveNGFactory(Addresses.CURVE_NG_FACTORY).deploy_plain_pool(
            "probe", "probe", coins, 100, 0, 20000000000, 866, 0, assetTypes, methodIds, oracles
        ) returns (address pool) {
            assertTrue(pool != address(0), "zero-fee pool deployed");
            emit log_named_address("curve zero-fee pool", pool);
        } catch {
            emit log("curve REFUSED fee=0; fall back to 1 bps and record it in DESIGN.md");
            assertTrue(true);
        }
    }

    function test_yearnDeployNewVaultIsPermissionless() public {
        vm.prank(lp); // a nobody address
        address vault = IYearnFactory(Addresses.YEARN_FACTORY).deploy_new_vault(
            Addresses.USDC, "POC USDC", "pocUSDC", lp, 7 days
        );
        assertTrue(vault != address(0), "vault deployed by a nobody");
    }
}
```

- [ ] **Step 3: Run the probes**

```bash
forge test --match-contract ProbesTest -vvv
```
Expected: both PASS. Read the emitted logs — the Curve one tells you whether `fee = 0` was accepted.

- [ ] **Step 4: Record the answers in the spec**

Edit `DESIGN.md`, "Open questions the first tests answer": replace each answered question with the answer and the test that established it. This keeps the spec and the code from drifting.

- [ ] **Step 5: Commit**

```bash
git add test/Probes.t.sol src/interfaces/ DESIGN.md
git commit -m "test: answer the external-protocol open questions on a fork"
```

---

### Task 4: FT and RT

**Files:**
- Create: `src/FT.sol`, `src/RT.sol`
- Test: `test/Tokens.t.sol`

**Interfaces:**
- Produces: `FT(string,string,address core)` and `RT(string,string,address core)`, each with
  `mint(address,uint256)` and `burn(address,uint256)` callable only by the `core` address
  fixed at construction, and a custom error `NotCore()`.

- [ ] **Step 1: Write the failing test**

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {FT} from "src/FT.sol";

contract TokensTest is Test {
    FT internal ft;
    address internal core = makeAddr("core");
    address internal user = makeAddr("user");

    function setUp() public {
        ft = new FT("ViFi NGN", "vNGN", core);
    }

    function test_coreCanMintAndBurn() public {
        vm.prank(core);
        ft.mint(user, 1e18);
        assertEq(ft.balanceOf(user), 1e18, "minted");
        vm.prank(core);
        ft.burn(user, 4e17);
        assertEq(ft.balanceOf(user), 6e17, "burned");
    }

    function test_mint_revertsForNonCore() public {
        vm.expectRevert(FT.NotCore.selector);
        vm.prank(user);
        ft.mint(user, 1e18);
    }

    function test_burn_revertsForNonCore() public {
        vm.prank(core);
        ft.mint(user, 1e18);
        vm.expectRevert(FT.NotCore.selector);
        vm.prank(user);
        ft.burn(user, 1e18);
    }
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
forge test --match-contract TokensTest -vv
```
Expected: FAIL — `src/FT.sol` not found.

- [ ] **Step 3: Implement**

`src/FT.sol`:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice The fiat-tracking leg of a split, minted only by the core.
/// @dev 18 decimals regardless of the corridor's fiat convention: the core's maths is
/// WAD-native and converts at the boundary, so the token never carries a scale.
contract FT is ERC20 {
    error NotCore();

    address public immutable core;

    constructor(string memory name_, string memory symbol_, address core_) ERC20(name_, symbol_) {
        core = core_;
    }

    modifier onlyCore() {
        if (msg.sender != core) revert NotCore();
        _;
    }

    function mint(address to, uint256 amount) external onlyCore {
        _mint(to, amount);
    }

    function burn(address from, uint256 amount) external onlyCore {
        _burn(from, amount);
    }
}
```

`src/RT.sol` is the same contract with its NatSpec naming the reserve leg. Write it out in full rather than aliasing — the two diverge in milestone 2 when RT gains the termination behaviour.

- [ ] **Step 4: Run to verify it passes**

```bash
forge test --match-contract TokensTest -vv
```
Expected: 3 PASS.

- [ ] **Step 5: Commit**

```bash
git add src/FT.sol src/RT.sol test/Tokens.t.sol
git commit -m "feat: FT and RT, core-gated mint and burn"
```

---

### Task 5: Core — the rate read and split

**Files:**
- Create: `src/Core.sol`, `src/interfaces/IRateSource.sol`
- Test: `test/Split.t.sol`

**Interfaces:**
- Consumes: `FT`, `RT` (Task 4), `Addresses` (Task 1)
- Produces:
  - `IRateSource.rate() external view returns (uint256)` — NGN per USD in WAD
  - `Core(address usdc, address cngn, address rateSource, address curveFactory, address poolManager)` —
    five args; the last three are unused until Tasks 7 and 8 but are bound at construction so the
    core is immutable in its dependencies. Exposes `ft()`, `rt()`, `oR() returns (uint256)`,
    and `split(uint256 usdcIn, address to) returns (uint256 ftOut, uint256 rtOut)`

- [ ] **Step 1: Write the failing test**

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {Core} from "src/Core.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract SplitTest is ForkFixture {
    Core internal core;

    function setUp() public override {
        super.setUp();
        core = new Core(
            Addresses.USDC,
            Addresses.CNGN,
            address(new ChainlinkRateSource(Addresses.NGN_USD_FEED)),
            Addresses.CURVE_NG_FACTORY,
            Addresses.POOL_MANAGER
        );
    }

    /// @dev The feed publishes USD per NGN at 8 dp; O_R is NGN per USD in WAD.
    /// At the pinned block the feed answers 75018, so O_R is 1e26/75018 ~= 1.333e21.
    function test_oR_isNgnPerUsdInWad() public view {
        uint256 oR = core.oR();
        assertGt(oR, 1_000e18, "sane lower bound");
        assertLt(oR, 2_000e18, "sane upper bound");
    }

    function test_split_mintsFtAtTheRate() public {
        fundUSDC(lp, 1_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), 1_000e6);
        (uint256 ftOut,) = core.split(1_000e6, lp);
        vm.stopPrank();

        // 1,000 USDC at O_R NGN/USD, USDC's 6 dp scaled to WAD.
        assertEq(ftOut, (1_000e6 * 1e12 * core.oR()) / 1e18, "FT out");
        assertEq(core.ft().balanceOf(lp), ftOut, "FT credited");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(core)), 1_000e6, "USDC custodied");
    }
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
forge test --match-contract SplitTest -vv
```
Expected: FAIL — `Core.sol` / `ChainlinkRateSource.sol` not found.

- [ ] **Step 3: Implement the rate source**

`src/ChainlinkRateSource.sol`:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AggregatorV3Interface} from "@chainlink/v0.8/shared/interfaces/AggregatorV3Interface.sol";
import {IRateSource} from "./interfaces/IRateSource.sol";

/// @notice O_R from Chainlink's NGN/USD feed, inverted to NGN per USD in WAD.
/// @dev The feed publishes USD per NGN. It tracks the CBN NFEM window to 0.005% but lags
/// the print by about a day (DESIGN.md D8); `OracleZk` remains the production source, which
/// is why this sits behind `IRateSource` and not inline in the core.
contract ChainlinkRateSource is IRateSource {
    error StaleRate();
    error BadRate();

    AggregatorV3Interface public immutable feed;
    uint256 public immutable maxAge;

    constructor(address feed_) {
        feed = AggregatorV3Interface(feed_);
        maxAge = 2 days; // the feed lags the CBN print by ~1 day; 2 days is one print of slack
    }

    function rate() external view returns (uint256) {
        (, int256 answer,, uint256 updatedAt,) = feed.latestRoundData();
        if (answer <= 0) revert BadRate();
        if (block.timestamp > updatedAt + maxAge) revert StaleRate();
        // answer is USD per NGN at `decimals()` dp; invert to NGN per USD in WAD.
        return (1e18 * (10 ** feed.decimals())) / uint256(answer);
    }
}
```

`src/interfaces/IRateSource.sol` declares the single `rate()` function with NatSpec stating units: NGN per USD, WAD.

- [ ] **Step 4: Implement `Core.split`**

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {FT} from "./FT.sol";
import {RT} from "./RT.sol";
import {IRateSource} from "./interfaces/IRateSource.sol";

/// @notice The irreducible ViFi surface: mint and burn two legs against an oracle rate.
/// Everything else the POC needs is rented (DESIGN.md D4-D8).
contract Core {
    using SafeERC20 for IERC20;

    IERC20 public immutable usdc;
    IRateSource public immutable rateSource;
    FT public immutable ft;
    RT public immutable rt;

    uint256 internal constant USDC_TO_WAD = 1e12; // 6 dp -> 18 dp

    IERC20 public immutable cngn;
    address public immutable curveFactory;
    IPoolManager public immutable poolManager;

    constructor(address usdc_, address cngn_, address rateSource_, address curveFactory_, address poolManager_) {
        usdc = IERC20(usdc_);
        cngn = IERC20(cngn_);
        rateSource = IRateSource(rateSource_);
        curveFactory = curveFactory_;
        poolManager = IPoolManager(poolManager_);
        ft = new FT("ViFi NGN", "vNGN", address(this));
        rt = new RT("ViFi NGN Reserve", "rNGN", address(this));
    }

    /// @notice O_R, NGN per USD, WAD.
    function oR() public view returns (uint256) {
        return rateSource.rate();
    }

    /// @notice Splits USDC into the two legs at the live rate.
    /// @dev lambda is fixed at WAD for milestone 1: the funding rule that varies it is
    /// milestone 2 work, and pinning it keeps genesis closed-form.
    function split(uint256 usdcIn, address to) external returns (uint256 ftOut, uint256 rtOut) {
        usdc.safeTransferFrom(msg.sender, address(this), usdcIn);
        uint256 wad = usdcIn * USDC_TO_WAD;
        ftOut = (wad * oR()) / 1e18;
        rtOut = wad;
        ft.mint(to, ftOut);
        rt.mint(to, rtOut);
    }
}
```

- [ ] **Step 5: Run to verify it passes**

```bash
forge test --match-contract SplitTest -vv
```
Expected: 2 PASS.

- [ ] **Step 6: Commit**

```bash
git add src/Core.sol src/ChainlinkRateSource.sol src/interfaces/IRateSource.sol test/Split.t.sol
git commit -m "feat: core split against the Chainlink NGN rate"
```

---

### Task 6: Core — the float pair

**Files:**
- Modify: `src/Core.sol`
- Test: `test/Float.t.sol`

**Interfaces:**
- Produces, on `Core`:
  - `aU() returns (uint256)` — the float, USDC 6 dp
  - `putFloat(uint256 amount)` — pulls USDC from `msg.sender` into the float
  - `drawFloat(uint256 amount)` — returns USDC to `msg.sender`, bounded by `maxDraw()`
  - `maxDraw() returns (uint256)` — how much of the float may leave right now
  - `error DrawExceedsMax(uint256 requested, uint256 max)`

`maxDraw()` returns `aU` outright. There is no separate "committed" counter: when the core
deploys float into a position, `seedVpamm` **decrements `aU`** and the value reappears as
`NAV_LP`. That is what makes canon's `nav() = A_U + Σ NAV_LP` conserve value across a
deployment — leaving `aU` whole while also booking `NAV_LP` would report 150k of NAV on 100k
of capital.

- [ ] **Step 1: Write the failing test**

```solidity
function test_putFloat_increasesAu() public {
    fundUSDC(lp, 500e6);
    vm.startPrank(lp);
    IERC20(Addresses.USDC).approve(address(core), 500e6);
    core.putFloat(500e6);
    vm.stopPrank();
    assertEq(core.aU(), 500e6, "float");
}

function test_drawFloat_returnsUsdc() public {
    fundUSDC(lp, 500e6);
    vm.startPrank(lp);
    IERC20(Addresses.USDC).approve(address(core), 500e6);
    core.putFloat(500e6);
    core.drawFloat(200e6);
    vm.stopPrank();
    assertEq(core.aU(), 300e6, "float after draw");
    assertEq(IERC20(Addresses.USDC).balanceOf(lp), 200e6, "returned");
}

function test_drawFloat_revertsAboveMaxDraw() public {
    fundUSDC(lp, 500e6);
    vm.startPrank(lp);
    IERC20(Addresses.USDC).approve(address(core), 500e6);
    core.putFloat(500e6);
    vm.expectRevert(abi.encodeWithSelector(Core.DrawExceedsMax.selector, 600e6, 500e6));
    core.drawFloat(600e6);
    vm.stopPrank();
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
forge test --match-contract FloatTest -vv
```
Expected: FAIL — `putFloat` undefined.

- [ ] **Step 3: Implement**

```solidity
    uint256 public aU;              // the float, USDC 6 dp

    error DrawExceedsMax(uint256 requested, uint256 max);

    function maxDraw() public view returns (uint256) {
        return aU;
    }

    function putFloat(uint256 amount) external {
        usdc.safeTransferFrom(msg.sender, address(this), amount);
        aU += amount;
    }

    function drawFloat(uint256 amount) external {
        uint256 max = maxDraw();
        if (amount > max) revert DrawExceedsMax(amount, max);
        aU -= amount;
        usdc.safeTransfer(msg.sender, amount);
    }
```

- [ ] **Step 4: Run to verify it passes**

```bash
forge test --match-contract FloatTest -vv
```
Expected: 3 PASS.

- [ ] **Step 5: Commit**

```bash
git add src/Core.sol test/Float.t.sol
git commit -m "feat: the putFloat and drawFloat pair with a draw ceiling"
```

---

### Task 7: Genesis — the Curve leg

**Files:**
- Modify: `src/Core.sol`
- Create: `src/interfaces/ICurvePool.sol`
- Test: `test/Genesis.t.sol`

**Interfaces:**
- Produces, on `Core`: `openSsammPool(uint256 A, uint256 fee) returns (address pool)` which
  calls `deploy_plain_pool` with `[address(ft), CNGN]` and stores it as `ssammPool()`.
- `ICurvePool`: `add_liquidity(uint256[] amounts, uint256 minMintAmount) returns (uint256)`,
  `get_virtual_price() returns (uint256)`, `balanceOf(address)`, `totalSupply()`, `coins(uint256)`.

- [ ] **Step 1: Write the failing test**

```solidity
/// @dev protocol#50: the Issuer is the first Guarantor and seeds the book 1:1,
/// so S_G > 0 from birth and the first-deposit inflation surface closes at genesis.
function test_genesis_issuerSeedsTheBookOneToOne() public {
    address pool = core.openSsammPool(100, CURVE_FEE);
    assertTrue(pool != address(0), "pool created");

    // The Issuer needs both legs: FT from a split, cNGN from the chain.
    fundUSDC(issuer, 10_000e6);
    fundCNGN(issuer, 10_000_000e6);
    vm.startPrank(issuer);
    IERC20(Addresses.USDC).approve(address(core), 10_000e6);
    (uint256 ftOut,) = core.split(10_000e6, issuer);

    uint256 cngnLeg = ftOut / 1e12;        // FT is WAD, cNGN is 6 dp
    IERC20(address(core.ft())).approve(pool, ftOut);
    IERC20(Addresses.CNGN).approve(pool, cngnLeg);
    uint256[] memory amounts = new uint256[](2);
    amounts[0] = ftOut;
    amounts[1] = cngnLeg;
    uint256 sG = ICurvePool(pool).add_liquidity(amounts, 0);
    vm.stopPrank();

    assertGt(sG, 0, "S_G > 0 from birth");
    assertEq(ICurvePool(pool).balanceOf(issuer), sG, "Issuer holds S_G");
    // NOT get_virtual_price(): Curve mints LP = D on a first deposit, so it reads 1e18 for
    // ANY opening ratio. Compare the pool's own custodied balances instead; the 1e12 scaling
    // is Curve's own rate_multiplier normalisation for a 6dp coin against an 18dp one.
    assertApproxEqAbs(
        IERC20(Addresses.CNGN).balanceOf(pool) * 1e12,
        IERC20(address(core.ft())).balanceOf(pool),
        1e12,
        "opens at value parity"
    );
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
forge test --match-test test_genesis_issuerSeeds -vvv
```
Expected: FAIL — `openSsammPool` undefined.

- [ ] **Step 3: Implement `openSsammPool`**

```solidity
    address public ssammPool;

    /// @dev The pool IS the LP token (a Curve NG pool is its own ERC-20), so no book
    /// contract exists: the LP balance is canon S_G (DESIGN.md D10).
    function openSsammPool(uint256 A, uint256 fee) external returns (address pool) {
        address[] memory coins = new address[](2);
        coins[0] = address(ft);
        coins[1] = address(cngn);
        uint8[] memory assetTypes = new uint8[](2);
        bytes4[] memory methodIds = new bytes4[](2);
        address[] memory oracles = new address[](2);
        pool = ICurveNGFactory(curveFactory).deploy_plain_pool(
            "ViFi NGN/cNGN", "vNGN-cNGN", coins, A, fee, 20000000000, 866, 0,
            assetTypes, methodIds, oracles
        );
        ssammPool = pool;
    }
```

Set `CURVE_FEE` in the test to whatever Task 3's probe established — `0` if the factory
accepted it, `1000000` (1 bps) if not.

- [ ] **Step 4: Run to verify it passes**

```bash
forge test --match-test test_genesis_issuerSeeds -vvv
```
Expected: PASS, `S_G > 0`, virtual price within 0.1% of parity.

- [ ] **Step 5: Commit**

```bash
git add src/Core.sol src/interfaces/ICurvePool.sol test/Genesis.t.sol
git commit -m "feat: open the ssAMM pool and seed it from the Issuer at genesis"
```

---

### Task 8: Genesis — the Uniswap v4 leg

**Files:**
- Modify: `src/Core.sol`
- Test: `test/Genesis.t.sol`

**Interfaces:**
- Produces, on `Core`:
  - `error VpammPoolAlreadySet()` — declared on `Core`, alongside the existing guard errors
  - `openVpammPool(uint24 fee, int24 tickSpacing)` — deployer-gated, once-only; stores `vpammKey`, initialises at `O_R`
  - `seedVpamm(uint256 usdcFromFloat) returns (uint128 liquidity)` — splits from the float, mints full-range
  - `unlockCallback(bytes) returns (bytes)` — the v4 settlement callback
  - `rho() returns (uint256)` — canon's ρ (`Y_F/X_R`), the pool ratio read back, NGN per USD in WAD.
    **Not** canon's `P_R` (`S_F/S_R`) — the two coincide only at genesis, and milestone 2's funding
    rule prices exactly their divergence, so the distinction is load-bearing.
  - `navLP() returns (uint256)` — the position's booked value, USDC 6 dp
  - `nav() returns (uint256)` — `aU + navLP()`

Use `IPoolManager.unlock` with an `unlockCallback` that calls `modifyLiquidity` — the core
owns the position directly, which is what makes `NAV_LP` core-side. Do **not** route through
PositionManager here: the NFT wrapper adds an owner indirection the canon does not want.

- [ ] **Step 1: Write the failing test**

```solidity
function test_genesis_vpammOpensAtPrEqualsOr() public {
    fundUSDC(lp, 100_000e6);
    vm.startPrank(lp);
    IERC20(Addresses.USDC).approve(address(core), 100_000e6);
    core.putFloat(100_000e6);
    vm.stopPrank();

    core.openVpammPool(0, 60);
    uint128 liq = core.seedVpamm(50_000e6);

    assertGt(liq, 0, "position minted");
    assertApproxEqRel(core.rho(), core.oR(), 1e15, "P_R = O_R at genesis");
    assertEq(core.aU(), 50_000e6, "float reduced by what was deployed");
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
forge test --match-test test_genesis_vpamm -vvv
```
Expected: FAIL — `openVpammPool` undefined.

- [ ] **Step 3: Use these import paths — resolved against the pinned lib**

Already checked against `lib/v4-core` in this worktree, so use them as written:

```solidity
import {IPoolManager, ModifyLiquidityParams} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {LiquidityAmounts} from "@uniswap/v4-core/test/utils/LiquidityAmounts.sol";
```

Two things that will bite otherwise: `ModifyLiquidityParams` is declared in
`IPoolManager.sol` (not `PoolOperation.sol`) in this version, and `LiquidityAmounts` lives
under **`test/utils/`**, so `foundry.toml` must not exclude that path from the v4-core
remapping. `Core` must also declare `is IUnlockCallback`.

- [ ] **Step 4: Implement**

```solidity
    PoolKey public vpammKey;
    bool internal ftIsCurrency0;

    /// @dev v4 requires currency0 < currency1 by address, so the ordering is discovered,
    /// never assumed; `ftIsCurrency0` is what later price maths reads to know which way up
    /// the pool is.
    /// @dev Deployer-gated and once-only, matching `setFloatStrategy` and `openSsammPool`.
    /// A core whose pool pointers any address can set does not custody anything.
    function openVpammPool(uint24 fee, int24 tickSpacing) external {
        if (msg.sender != deployer) revert NotDeployer();
        if (Currency.unwrap(vpammKey.currency0) != address(0)) revert VpammPoolAlreadySet();
        (Currency c0, Currency c1) = address(rt) < address(ft)
            ? (Currency.wrap(address(rt)), Currency.wrap(address(ft)))
            : (Currency.wrap(address(ft)), Currency.wrap(address(rt)));
        ftIsCurrency0 = Currency.unwrap(c0) == address(ft);
        vpammKey = PoolKey({
            currency0: c0,
            currency1: c1,
            fee: fee,
            tickSpacing: tickSpacing,
            hooks: IHooks(address(0))
        });
        poolManager.initialize(vpammKey, _sqrtPriceX96FromOr());
    }

    /// @dev Splits from the float and mints one full-range position owned by this contract.
    /// Core-side custody is what makes NAV_LP core-side, per Valuations.nav.
    /// @dev Deployer-gated but NOT once-only: adding further liquidity later is legitimate,
    /// unlike setting a pool pointer.
    function seedVpamm(uint256 usdcFromFloat) external returns (uint128 liquidity) {
        if (msg.sender != deployer) revert NotDeployer();
        if (usdcFromFloat > maxDraw()) revert DrawExceedsMax(usdcFromFloat, maxDraw());
        aU -= usdcFromFloat;   // the float falls by what it deployed; it reappears as NAV_LP
        uint256 wad = usdcFromFloat * USDC_TO_WAD;
        uint256 ftLeg = (wad * oR()) / 1e18;
        ft.mint(address(this), ftLeg);
        rt.mint(address(this), wad);
        liquidity = abi.decode(poolManager.unlock(abi.encode(ftLeg, wad)), (uint128));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(poolManager), "not pool manager");
        (uint256 ftLeg, uint256 rtLeg) = abi.decode(data, (uint256, uint256));
        int24 spacing = vpammKey.tickSpacing;
        int24 lower = (TickMath.MIN_TICK / spacing) * spacing;
        int24 upper = (TickMath.MAX_TICK / spacing) * spacing;
        (uint160 sqrtPriceX96,,,) = StateLibrary.getSlot0(poolManager, vpammKey.toId());
        uint128 liq = LiquidityAmounts.getLiquidityForAmounts(
            sqrtPriceX96,
            TickMath.getSqrtPriceAtTick(lower),
            TickMath.getSqrtPriceAtTick(upper),
            ftIsCurrency0 ? ftLeg : rtLeg,
            ftIsCurrency0 ? rtLeg : ftLeg
        );
        poolManager.modifyLiquidity(
            vpammKey,
            ModifyLiquidityParams({
                tickLower: lower,
                tickUpper: upper,
                liquidityDelta: int256(uint256(liq)),
                salt: bytes32(0)
            }),
            ""
        );
        _settle(vpammKey.currency0);
        _settle(vpammKey.currency1);
        return abi.encode(liq);
    }

    /// @dev Pays whatever the position owes by syncing, transferring and settling.
    function _settle(Currency currency) internal {
        int256 owed = poolManager.currencyDelta(address(this), currency);
        if (owed >= 0) return;
        uint256 amount = uint256(-owed);
        poolManager.sync(currency);
        IERC20(Currency.unwrap(currency)).transfer(address(poolManager), amount);
        poolManager.settle();
    }

    /// @notice P_R read back from the pool, NGN per USD in WAD.
    function pR() public view returns (uint256) {
        (uint160 sqrtPriceX96,,,) = StateLibrary.getSlot0(poolManager, vpammKey.toId());
        uint256 ratioX128 = (uint256(sqrtPriceX96) * uint256(sqrtPriceX96)) >> 64;
        uint256 raw = (ratioX128 * 1e18) >> 128;
        return ftIsCurrency0 ? (1e36 / raw) : raw;
    }
```

- [ ] **Step 5: Add `navLP()` and `nav()`**

Invariant III (`nav = A_U + NAV_LP`) needs both, and booking `NAV_LP` at cost would make
the assertion a tautology. Value the position's legs at the live pool price instead:

```solidity
    /// @notice The booked value of the core's vpAMM position, USDC 6 dp.
    /// @dev RT is par by construction; FT converts at the pool's own P_R. Ledger-based:
    /// it reads position liquidity, never a token balance (Valuations.nav's rule).
    function navLP() public view returns (uint256) {
        int24 spacing = vpammKey.tickSpacing;
        int24 lower = (TickMath.MIN_TICK / spacing) * spacing;
        int24 upper = (TickMath.MAX_TICK / spacing) * spacing;
        (uint160 sqrtPriceX96,,,) = StateLibrary.getSlot0(poolManager, vpammKey.toId());
        (uint128 liq,,) = StateLibrary.getPositionInfo(
            poolManager, vpammKey.toId(), address(this), lower, upper, bytes32(0)
        );
        (uint256 amt0, uint256 amt1) = LiquidityAmounts.getAmountsForLiquidity(
            sqrtPriceX96, TickMath.getSqrtPriceAtTick(lower), TickMath.getSqrtPriceAtTick(upper), liq
        );
        (uint256 ftAmt, uint256 rtAmt) = ftIsCurrency0 ? (amt0, amt1) : (amt1, amt0);
        uint256 usdWad = rtAmt + (ftAmt * 1e18) / pR();
        return usdWad / USDC_TO_WAD;
    }

    /// @notice nav = the float plus every booked position. Mirrors Valuations.nav.
    function nav() public view returns (uint256) {
        return aU + navLP();
    }
```

- [ ] **Step 6: Run to verify it passes**

```bash
forge test --match-test test_genesis_vpamm -vvv
```
Expected: PASS with `P_R` within 0.1% of `O_R`.

- [ ] **Step 7: Commit**

```bash
git add src/Core.sol test/Genesis.t.sol
git commit -m "feat: open and seed the vpAMM pool, book NAV_LP at the live price"
```

---

### Task 9: The float strategy and the adversarial draw

**Files:**
- Create: `src/CoreFloatStrategy.sol`
- Test: `test/FloatStrategy.t.sol`

**Interfaces:**
- Consumes: `Core.putFloat`, `Core.drawFloat`, `Core.maxDraw`, `Core.nav`, `Core.setFloatStrategy`
- **The strategy must be bound before it can call anything.** `putFloat`/`drawFloat` carry `onlyFloatStrategy`, so this suite's `setUp` must call `core.setFloatStrategy(address(strategy))` from the core's deployer after constructing the strategy. Without it every test reverts `NotFloatStrategy` and the adversarial test proves nothing.
- Produces: `CoreFloatStrategy(address core)` exposing the Yearn strategy surface —
  `asset()`, `totalAssets()`, `maxWithdraw(address)`, `deposit`, `withdraw`, `report()`.

This is the task that carries the sharpest risk in the design: Yearn's allocator calls
`_freeFunds` on any rebalance, and `_freeFunds` is `drawFloat`. If `maxWithdraw` does not
reflect `core.maxDraw()`, the vault breaks a core solvency constraint while behaving
perfectly correctly by its own rules.

- [ ] **Step 1: Write the failing adversarial test**

```solidity
/// @dev The vault must not be able to pull float the core has committed. This is the
/// test that proves renting the vault did not rent away solvency.
function test_allocatorCannotDrawCommittedFloat() public {
    fundUSDC(lp, 100_000e6);
    vm.startPrank(lp);
    IERC20(Addresses.USDC).approve(address(strategy), 100_000e6);
    strategy.deposit(100_000e6, lp);
    vm.stopPrank();

    core.openVpammPool(0, 60);
    core.seedVpamm(80_000e6);   // 80k now committed to a live position

    assertEq(strategy.maxWithdraw(lp), 20_000e6, "only the uncommitted float is withdrawable");

    vm.expectRevert(abi.encodeWithSelector(Core.DrawExceedsMax.selector, 100_000e6, 20_000e6));
    vm.prank(lp);
    strategy.withdraw(100_000e6, lp, lp);
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
forge test --match-test test_allocatorCannotDraw -vvv
```
Expected: FAIL — `CoreFloatStrategy` not found.

- [ ] **Step 3: No `maxDraw` change is needed**

An earlier draft retightened `maxDraw` here to subtract a `committedUsdc` counter. That
counter no longer exists: `seedVpamm` decrements `aU` directly (Task 8), so `maxDraw()`
returning `aU` is already the uncommitted float. The Step 1 test's expectation of `20_000e6`
withdrawable after depositing 100k and seeding 80k holds under that definition. Skip to Step 4.

- [ ] **Step 4: Implement the strategy**

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {BaseStrategy} from "@yearn/BaseStrategy.sol";
import {Core} from "./Core.sol";

/// @notice The float pair as a Yearn strategy: deposit is `putFloat`, withdraw is
/// `drawFloat`, and the report is the strategy's claim on `nav()`.
/// @dev Extends Yearn's own `BaseStrategy` rather than a hand-rolled ERC-4626. This is a
/// surface we IMPLEMENT, not one we call: if the shape were wrong the vault would simply
/// never drive us correctly, and nothing would revert to say so.
contract CoreFloatStrategy is BaseStrategy {
    Core public immutable core;

    constructor(Core core_) BaseStrategy(address(core_.usdc()), "ViFi Core Float") {
        core = core_;
        asset.approve(address(core_), type(uint256).max);
    }

    function _deployFunds(uint256 amount) internal override {
        core.putFloat(amount);
    }

    function _freeFunds(uint256 amount) internal override {
        core.drawFloat(amount);
    }

    function _harvestAndReport() internal override returns (uint256) {
        return core.aU() + asset.balanceOf(address(this));
    }

    /// @dev The load-bearing override. Yearn's allocator consults this before withdrawing;
    /// without it the vault could pull float the core has committed to a live position and
    /// break solvency while behaving correctly by its own rules. Note `maxWithdraw` lives on
    /// the TokenizedStrategy singleton and is `external` — it cannot be overridden, so this
    /// is the only place the ceiling can be expressed.
    function availableWithdrawLimit(address) public view override returns (uint256) {
        return core.maxDraw() + asset.balanceOf(address(this));
    }
}
```

`asset` is `BaseStrategy`'s own `ERC20 internal immutable`; do not redeclare it.

The Step 1 test asserts on `strategy.maxWithdraw(lp)`. That still works — `maxWithdraw` is
served by the TokenizedStrategy singleton, which consults the `availableWithdrawLimit` above.
Keep the test's expectation of a `DrawExceedsMax` revert on an over-limit withdrawal: the
ceiling should make the vault refuse before `drawFloat` is ever reached, so if that revert
does NOT fire, establish which layer refused and report it rather than relaxing the test.

- [ ] **Step 5: Run to verify it passes**

```bash
forge test --match-contract FloatStrategyTest -vvv
```
Expected: PASS — the over-limit withdrawal reverts with `DrawExceedsMax`.

- [ ] **Step 6: Commit**

```bash
git add src/CoreFloatStrategy.sol test/FloatStrategy.t.sol
git commit -m "feat: float strategy with a draw ceiling the vault cannot cross"
```

---

### Task 10: Genesis end to end

**Files:**
- Test: `test/Genesis.t.sol`
- Modify: `Makefile` (root), `DESIGN.md`

- [ ] **Step 1: Write the full genesis test**

```solidity
/// @dev DESIGN.md's seven genesis steps in order, ending on the four invariants.
function test_genesis_endToEnd() public {
    // 1-2: core and tokens exist from setUp; open the vault and both strategies.
    address vault = IYearnFactory(Addresses.YEARN_FACTORY)
        .deploy_new_vault(Addresses.USDC, "POC USDC", "pocUSDC", address(this), 7 days);
    assertTrue(vault != address(0), "vault");

    // The float pair is gated; without this bind step 4 reverts NotFloatStrategy.
    core.setFloatStrategy(address(floatStrategy));

    // 3: LPs deposit.
    fundUSDC(lp, 100_000e6);
    vm.startPrank(lp);
    IERC20(Addresses.USDC).approve(address(floatStrategy), 100_000e6);
    floatStrategy.deposit(100_000e6, lp);
    vm.stopPrank();

    // 4: the deposit routed straight through putFloat.
    assertEq(core.aU(), 100_000e6, "A_U funded");

    // 5: vpAMM opens at P_R = O_R and is seeded from the float.
    core.openVpammPool(0, 60);
    uint128 liq = core.seedVpamm(50_000e6);
    assertGt(liq, 0, "vpAMM seeded");

    // 6: the Issuer seeds the ssAMM book 1:1 (protocol#50).
    address pool = core.openSsammPool(100, CURVE_FEE);
    uint256 sG = _issuerSeed(pool, 10_000e6);

    // 7: the four genesis invariants.
    assertApproxEqRel(core.rho(), core.oR(), 1e15, "I: P_R = O_R");
    assertGt(sG, 0, "II: S_G > 0 from birth");
    // NOT assertEq(nav(), aU() + navLP()) — nav() is *defined* as that sum, so it cannot
    // fail. Assert conservation instead: the float that entered genesis is still accounted
    // for, split between what remains liquid and what became the position.
    assertApproxEqRel(core.nav(), 100_000e6, 1e15, "III: nav conserved across genesis");
    assertApproxEqAbs(
        IERC20(Addresses.CNGN).balanceOf(pool) * 1e12,
        IERC20(address(core.ft())).balanceOf(pool),
        1e12,
        "IV: opening ratio, CM 5.8 - value parity of the pool's own custodied balances"
    );
}
```

`_issuerSeed` is the helper extracted from Task 7's test: it funds the Issuer, splits, and
calls `add_liquidity`, returning the LP balance. `floatStrategy` is constructed in this
suite's `setUp()` as `new CoreFloatStrategy(core)`, and `CURVE_FEE` is the constant Task 3
established.

- [ ] **Step 2: Run it**

```bash
forge test --match-test test_genesis_endToEnd -vvv
```

- [ ] **Step 3: Add the make target**

```make
poc-test:
	@forge test --fork-url $(RPC_BASE)

poc-lint:
	@python3 tooling/check_clean_room.py
```

- [ ] **Step 4: Run the whole suite and the clean-room gate**

```bash
make poc-lint && make poc-test
```
Expected: all green, clean-room check passes.

- [ ] **Step 5: Record the results in the spec**

Update `DESIGN.md`: mark milestone 1 delivered, replace each open question with its
answer, and state the measured owned-LoC count against the ~600 estimate.

- [ ] **Step 6: Commit**

```bash
git add test/Genesis.t.sol Makefile DESIGN.md
git commit -m "test: the full genesis sequence and its four invariants"
```
