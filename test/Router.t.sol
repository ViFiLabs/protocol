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

/// @notice `ViFiRouter`'s two core-gated vpAMM swap executors -- the acyclic half of the router
/// `expansion`/`contraction` will call.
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

    /// @dev The real mint leg, router-gated and driven as the bound router -- exactly how
    /// `expansion` will get R and F onto the core's own balance before ever calling the swap
    /// executors below. Parks `usdcIn * O_R` of FT and `usdcIn` (scaled to WAD) of RT
    /// directly onto `address(meta)`.
    function _mintOntoCore(bytes32 id, uint256 usdcIn) internal {
        fundUSDC(address(router), usdcIn);
        vm.startPrank(address(router));
        IERC20(Addresses.USDC).approve(address(meta), usdcIn);
        meta.exposed_mint(id, usdcIn);
        vm.stopPrank();
    }

    /// @dev The token move the core would make before calling `swapRForF`: approve the
    /// router for the R it is about to offer. Split into its own helper because both the
    /// happy path and the non-core revert test need the approval to exist -- the guard under
    /// test is the caller check, not a missing allowance.
    function _approveR(MetaVifi.Currency memory c, uint256 amount) internal {
        vm.prank(address(meta));
        c.rt.approve(address(router), amount);
    }

    function _approveF(MetaVifi.Currency memory c, uint256 amount) internal {
        vm.prank(address(meta));
        c.ft.approve(address(router), amount);
    }

    /// @notice The swap agrees with the constant-product formula read off the pool's own
    /// live reserves, not off the parked ledgers -- `X_R`/`Y_F` are read as `RT`/`FT`
    /// balances of the `PoolManager`. RT is exact by construction (the ssAMM never touches
    /// RT); the FT read is a proxy that happens to be exact HERE because this fixture never
    /// seeds the ssAMM, which would also hold FT against `rwaFiat`
    /// (`ViFiFactory.sol:277-283`) -- if a future fixture seeds both pools, this read would
    /// need to switch to the vpAMM position's own accounting the way `MetaVifi._marks` does
    /// (`src/MetaVifi.sol:2724-2740`). This is still the assertion that distinguishes a working
    /// swap from one that returns zero, or one that quietly used the wrong reserve.
    /// @dev NOT an exact match, and that is v4, not this contract. `Pool.swap` prices through
    /// `SqrtPriceMath` -- deriving a new sqrt price from the input, then the output from the
    /// sqrt-price delta -- which is mathematically equivalent to `y*dx/(x+dx)` only in the
    /// continuous limit; the Q96 fixed-point rounding at each of those two steps leaves a
    /// small residue a literal integer division does not carry. Measured on this fixture:
    /// 27,992 wei short of the naive formula on a ~6.53e22 result, a relative error of
    /// ~4.3e-19, short, consistent with rounding favoring the pool. The bound below (1e8) is
    /// still over 3,500x that residue -- enough to survive a change in genesis sizing without
    /// being wide enough to hide a wrong formula (a 1-pip fee alone would miss by 6.5e16, and
    /// reading the wrong reserve or the wrong direction misses by orders of magnitude more).
    function test_swapRForF_returnsTheConstantProductAmount() public {
        bytes32 id = _createNgn();
        _mintOntoCore(id, MINT_IN);
        MetaVifi.Currency memory c = meta.currency(id);

        uint256 rIn = 1_000e18;
        uint256 xR = c.rt.balanceOf(Addresses.POOL_MANAGER);
        uint256 yF = c.ft.balanceOf(Addresses.POOL_MANAGER);
        uint256 expectedFOut = Math.mulDiv(yF, rIn, xR + rIn);

        _approveR(c, rIn);
        vm.prank(address(meta));
        uint256 fOut = router.swapRForF(id, rIn);

        assertGt(fOut, 0, "the swap actually moved F, not a zero-value no-op");
        assertApproxEqAbs(
            fOut,
            expectedFOut,
            1e8,
            "fOut matches Y_F * rIn / (X_R + rIn) off the live reserves, up to v4's own sqrt-price rounding"
        );
    }

    /// @notice THE ROUTER HOLDS NOTHING AT REST, over real balances: the router ends the call
    /// holding neither leg of the pair it just swapped. Proven to have teeth by mutation:
    /// forwarding one wei less of F than the pool credited fails this assertion.
    /// @dev A zero balance on the router is necessary but not sufficient -- `_take` paying a
    /// wrong third party would also leave the router at zero, so the core's own balance is
    /// asserted too, closing the gap `test_swapFForRExactOut_deliversExactlyTheRequestedR`
    /// leaves open on the other direction.
    function test_swapRForF_holdsNothingAtRest() public {
        bytes32 id = _createNgn();
        _mintOntoCore(id, MINT_IN);
        MetaVifi.Currency memory c = meta.currency(id);

        uint256 rIn = 1_000e18;
        _approveR(c, rIn);
        uint256 fBefore = c.ft.balanceOf(address(meta));

        vm.prank(address(meta));
        uint256 fOut = router.swapRForF(id, rIn);

        assertEq(c.rt.balanceOf(address(router)), 0, "no R left behind");
        assertEq(c.ft.balanceOf(address(router)), 0, "no F left behind");
        assertEq(c.ft.balanceOf(address(meta)) - fBefore, fOut, "the core received every unit the swap returned");
    }

    /// @notice Exact-output delivers exactly `rOut`, not approximately -- checked on the
    /// core's own balance, since `_take` pays `metaVifi` directly rather than routing the
    /// proceeds back through this contract.
    function test_swapFForRExactOut_deliversExactlyTheRequestedR() public {
        bytes32 id = _createNgn();
        _mintOntoCore(id, MINT_IN);
        MetaVifi.Currency memory c = meta.currency(id);

        uint256 rOut = 500e18;
        _approveF(c, type(uint256).max);
        uint256 rBefore = c.rt.balanceOf(address(meta));

        vm.prank(address(meta));
        uint256 fIn = router.swapFForRExactOut(id, rOut, type(uint256).max);

        assertGt(fIn, 0, "the swap actually charged F, not a zero-cost no-op");
        assertEq(c.rt.balanceOf(address(meta)) - rBefore, rOut, "the core received exactly rOut, not approximately");
    }

    /// @notice Setting `maxFIn` one unit under the route's real cost refuses the swap by the
    /// named selector, with the exact cost pinned in the error -- never a bare
    /// `vm.expectRevert()`. `maxFIn` is INCLUSIVE: a route costing exactly the bound succeeds
    /// -- the boundary a bare `tooLow` case does not pin, since `>` and `>=` both refuse one
    /// unit under the real cost.
    /// @dev The real cost is discovered by executing the swap once against a snapshot and
    /// reverting the state, then replaying it for real against bounds pinned to that cost.
    /// Hardcoding an assumed cost would test this contract's arithmetic against itself;
    /// probing the pool is what makes this the pool's own number.
    function test_swapFForRExactOut_refusesAboveMaxFIn() public {
        bytes32 id = _createNgn();
        _mintOntoCore(id, MINT_IN);
        MetaVifi.Currency memory c = meta.currency(id);
        uint256 rOut = 500e18;
        _approveF(c, type(uint256).max);

        uint256 snapshot = vm.snapshotState();
        vm.prank(address(meta));
        uint256 realCost = router.swapFForRExactOut(id, rOut, type(uint256).max);
        vm.revertToState(snapshot);

        uint256 tooLow = realCost - 1;
        vm.prank(address(meta));
        vm.expectRevert(abi.encodeWithSelector(ViFiRouter.MaxFInExceeded.selector, realCost, tooLow));
        router.swapFForRExactOut(id, rOut, tooLow);

        vm.prank(address(meta));
        uint256 fIn = router.swapFForRExactOut(id, rOut, realCost);
        assertEq(fIn, realCost, "maxFIn is inclusive: a route costing exactly the bound is accepted");
    }

    /// @notice `onlyMetaVifi` refuses a caller that is not the bound `MetaVifi`, by the named
    /// selector -- the router's mirror of `MetaVifi.onlyRouter`.
    function test_swapRForF_refusesANonCoreCaller() public {
        bytes32 id = _createNgn();
        _mintOntoCore(id, MINT_IN);
        MetaVifi.Currency memory c = meta.currency(id);
        uint256 rIn = 1_000e18;
        _approveR(c, rIn);

        vm.expectRevert(ViFiRouter.NotMetaVifi.selector);
        router.swapRForF(id, rIn);
    }

    /// @notice The same gate on the exact-output executor -- `onlyMetaVifi` is applied
    /// independently to each function, so each earns its own coverage rather than trusting
    /// the sibling test above to stand in for it.
    function test_swapFForRExactOut_refusesANonCoreCaller() public {
        bytes32 id = _createNgn();
        _mintOntoCore(id, MINT_IN);
        MetaVifi.Currency memory c = meta.currency(id);
        _approveF(c, type(uint256).max);

        vm.expectRevert(ViFiRouter.NotMetaVifi.selector);
        router.swapFForRExactOut(id, 500e18, type(uint256).max);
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
