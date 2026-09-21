// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {HookMiner} from "v4-periphery/test/shared/HookMiner.sol";

/// @notice `ViFiRouter`'s construction and its lock discipline.
/// @dev THE TWO vpAMM EXECUTORS ARE GONE AND SO ARE THEIR TESTS. `swapRForF` and
/// `swapFForRExactOut` were the router's core-gated executors; the core holds v4's lock for its
/// own vpAMM legs now, which is what lets `VpammHook`'s door be a comparison against an
/// immutable rather than a trust assumption in this permissionless contract. The behaviour they
/// pinned moved to `VpammSwapLib.t.sol`; what stays here is the router's own.
/// @dev The fixture is `Mint.t.sol`'s, with one change: a REAL `ViFiRouter` is bound where
/// that fixture uses `makeAddr("router")`. `expansion`/`contraction` do not exist yet, so every
/// test below drives the executors the way custody eventually will -- `vm.prank(address(meta))`
/// plus the approval the real core would grant -- and gets the R/F sitting in `meta`'s own
/// balance from the real VARQ mint leg (`_mint`), driven through the test harness's
/// `exposed_mint` rather than a raw `ft.mint`/`rt.mint`.
contract RouterTest is ForkFixture {
    MetaVifiHarness internal meta;
    ViFiFactory internal factory;
    SSAMMHook internal hook;
    ViFiRouter internal router;
    address internal rateSource;

    // Mirrors Mint.t.sol's genesis sizing exactly -- the fixture that proved this
    // currency's registration and mint path, reused rather than re-derived.
    /// @dev ABOVE `PROVISION` BY THE BUFFER FLOOR, which is what makes this genesis fundable at
    /// all. `MetaVifi.deployableFloat()` holds back `navL() / 100` (canon's OQ-4 hardcoded
    /// minimum, `mechanism-mechanics/vault.md` Layer 2), and before any currency exists `navL()`
    /// IS this float -- so a float seeded at exactly the provision refuses its own genesis.
    /// `p + p / 99` is the smallest seed whose deployable slice is exactly `p`, which keeps
    /// `PROVISION` below meaning what it meant before the floor landed.
    uint256 internal constant GENESIS_FLOAT = PROVISION + PROVISION / 99;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant MINT_IN = 10_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    function setUp() public override {
        super.setUp();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED, ORACLE_MAX_AGE));
        meta = _deployGovernedHarness(RR_MAX);
        router = new ViFiRouter(Addresses.POOL_MANAGER, address(meta));
        meta.setVault(lp);
        meta.setRouter(address(router));
        factory = new ViFiFactory(meta, MAX_GAMMA);
        meta.setFactory(address(factory));
    }

    /// @dev The hook's permissions are the bottom 14 bits of its address, so it can only be
    /// deployed at a mined CREATE2 salt -- `Mint.t.sol`'s own routine.
    /// @dev Fills the float through the bound strategy, the only route into aU.
    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    /// @dev One mined hook per currency: `BaseCustomCurve` binds a single `PoolKey`, so a
    /// second currency cannot reuse the first's. `hook` keeps the most recent.
    function _createNgn() internal returns (bytes32) {
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        return factory.createCurrency(
            ViFiFactory.CurrencyParams({
                code: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @notice `unlockCallback` is external, so a direct call from anywhere but the bound
    /// `PoolManager` must be refused by name rather than let an arbitrary caller decode an
    /// attacker-supplied `SwapCallbackParams` and drive `poolManager.swap` on the router's
    /// own behalf.
    function test_unlockCallback_refusesANonPoolManagerCaller() public {
        vm.expectRevert(ViFiRouter.NotPoolManager.selector);
        router.unlockCallback("");
    }

    /// @notice Only the deploying router may bind `metaVifi`, and only away from the zero
    /// address -- `metaVifi` is immutable and privilege-gating, so a zero binding would
    /// permanently brick `onlyMetaVifi` (mirrors `BaseAYCAdapter`'s own `metaVifi_` guard).
    function test_constructor_revertsOnZeroMetaVifi() public {
        vm.expectRevert(ViFiRouter.ZeroMetaVifi.selector);
        new ViFiRouter(Addresses.POOL_MANAGER, address(0));
    }
}
