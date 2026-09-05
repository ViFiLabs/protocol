// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {SusdsAdapter} from "src/SusdsAdapter.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {ExitMath} from "src/ExitMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {LiquidityAmounts} from "v4-core/test/utils/LiquidityAmounts.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {HookMiner} from "v4-periphery/test/shared/HookMiner.sol";

/// @notice `MetaVifi.contraction`, canon's P2 exit (task 3; `core-maths.md:294` Definition 7,
/// `:345-351`) -- the mirror of `Expansion.t.sol`'s entry: a holder buys back R from the vpAMM
/// with part of their committed fiat, exercises it against the rest at `P_R`, and is paid
/// the redeemed dollars.
/// @dev The fixture is `Expansion.t.sol`'s, extended: a contraction needs a holder with fiat,
/// so every test runs an `expansion` first and exits part of what it produced.
contract ContractionTest is ForkFixture {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    /// @dev Mirrors `Ayc.t.sol`'s ceiling exactly -- see that file for the rationale.
    uint256 internal constant MAX_GAIN_BPS = 2_000;

    MetaVifiHarness internal meta;
    ViFiFactory internal factory;
    SSAMMHook internal hook;
    ViFiRouter internal router;
    SusdsAdapter internal adapter;
    address internal rateSource;

    // Mirrors Expansion.t.sol's genesis sizing exactly.
    uint256 internal constant GENESIS_FLOAT = 100_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant EXPAND_IN = 10_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    function setUp() public override {
        super.setUp();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED));
        meta = new MetaVifiHarness(Addresses.USDC, Addresses.POOL_MANAGER, Addresses.POSITION_MANAGER);
        router = new ViFiRouter(Addresses.POOL_MANAGER, address(meta));
        meta.setFloatStrategy(lp);
        meta.setRouter(address(router));
        adapter = new SusdsAdapter(address(meta), MAX_GAIN_BPS);
        meta.setAdapter(address(adapter));
        hook = _deployHook();
        factory = new ViFiFactory(meta, hook);
        meta.setFactory(address(factory));
        hook.setFactory(address(factory));
    }

    /// @dev The hook's permissions are the bottom 14 bits of its address, so it can only be
    /// deployed at a mined CREATE2 salt (D28) -- `Expansion.t.sol`'s own routine.
    function _deployHook() internal returns (SSAMMHook fresh) {
        bytes memory args = abi.encode(Addresses.POOL_MANAGER, address(this));
        (address mined, bytes32 salt) = HookMiner.find(address(this), _flags(), type(SSAMMHook).creationCode, args);
        fresh = new SSAMMHook{salt: salt}(IPoolManager(Addresses.POOL_MANAGER), address(this));
        assertEq(address(fresh), mined, "the hook deployed at the mined salt");
    }

    function _flags() internal pure returns (uint160) {
        return uint160(Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG);
    }

    /// @dev Fills the float through the bound strategy, the only route into aU.
    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    function _createNgn() internal returns (bytes32) {
        _fillFloat(GENESIS_FLOAT);
        return _createCurrency("vNGN", PROVISION);
    }

    function _createCurrency(string memory symbol, uint256 provision) internal returns (bytes32) {
        return factory.createCurrency(
            ViFiFactory.CurrencyParams({
                name: string.concat("ViFi ", symbol),
                symbol: symbol,
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: provision,
                premium: PREMIUM,
                buffer: BUFFER,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev Drives `expansion` as the bound router would, mirroring `Expansion.t.sol`'s `_expansion`
    /// exactly -- this is how every test below gets a holder with fiat to exit.
    function _expansion(bytes32 id, uint256 usdcIn, address to) internal returns (uint256 ftOut) {
        fundUSDC(address(router), usdcIn);
        vm.startPrank(address(router));
        IERC20(Addresses.USDC).approve(address(meta), usdcIn);
        ftOut = meta.expansion(id, usdcIn, to);
        vm.stopPrank();
    }

    /// @dev The token move a real router would already have made -- pulled `exitF` off the
    /// end user -- before ever calling `contraction`: moves it onto the router and approves
    /// the core for it, mirroring how `_expansion` funds the router with USDC before
    /// `expansion`'s mint leg (`_mint`) pulls it.
    function _fundRouterWithFt(MetaVifi.Currency memory c, address from, uint256 exitF) internal {
        vm.prank(from);
        c.ft.transfer(address(router), exitF);
        vm.prank(address(router));
        IERC20(address(c.ft)).approve(address(meta), exitF);
    }

    /// @dev Drives `contraction` as the bound router would, exactly mirroring `_expansion`'s
    /// shape for the opposite leg.
    function _contraction(bytes32 id, address holder, uint256 exitF, address to) internal returns (uint256 usdcOut) {
        MetaVifi.Currency memory c = meta.currency(id);
        _fundRouterWithFt(c, holder, exitF);
        vm.prank(address(router));
        usdcOut = meta.contraction(id, exitF, to);
    }

    function _idle() internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(meta));
    }

    /// @dev Independent of `MetaVifi._reserves`: reads the vpAMM position's own live
    /// amounts the same way production does (full-range `LiquidityAmounts` off the pool's
    /// own `slot0` and the position's liquidity), so a test predicting `contraction`'s output
    /// off this is checking the contract's arithmetic against the pool's real state, not
    /// against a mocked stand-in for it.
    function _reserves(bytes32 id) internal view returns (uint256 xR, uint256 yF) {
        MetaVifi.Currency memory c = meta.currency(id);
        int24 lower = TickMath.minUsableTick(c.vpammKey.tickSpacing);
        int24 upper = TickMath.maxUsableTick(c.vpammKey.tickSpacing);
        PoolId pid = c.vpammKey.toId();
        IPoolManager pm = IPoolManager(Addresses.POOL_MANAGER);
        (uint160 sqrtPriceX96,,,) = pm.getSlot0(pid);
        (uint128 liq,,) = pm.getPositionInfo(pid, Addresses.POSITION_MANAGER, lower, upper, bytes32(c.tokenId));
        (uint256 amt0, uint256 amt1) = LiquidityAmounts.getAmountsForLiquidity(
            sqrtPriceX96, TickMath.getSqrtPriceAtTick(lower), TickMath.getSqrtPriceAtTick(upper), liq
        );
        (yF, xR) = c.ftIsCurrency0 ? (amt0, amt1) : (amt1, amt0);
    }

    /// @dev The exact value `contraction` is supposed to compute, read independently off the
    /// live pool and supply ratio right before the call -- `ExitMath.optimalR` itself is
    /// pure, so calling it here is not calling into the production contract, only its
    /// (separately, differentially tested) math library.
    function _optR(bytes32 id, uint256 exitF) internal view returns (uint256) {
        (uint256 xR, uint256 yF) = _reserves(id);
        return ExitMath.optimalR(exitF, xR, yF, meta.pR(id));
    }

    /// @notice `usdcOut` equals `Delta^opt_R` converted to 6dp with no fee, and the
    /// recipient's USDC balance rose by exactly it.
    /// @dev Production change this catches: paying `optR / 1e12` off a stale/recomputed
    /// root, or off `exitF` directly (skipping the quadratic entirely), moves `usdcOut` off
    /// this independently-computed expectation.
    function test_contraction_paysTheRedeemedDollars() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        address to = makeAddr("to");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        uint256 exitF = ftOut / 2;

        uint256 expectedOptR = _optR(id, exitF);
        uint256 toBalanceBefore = IERC20(Addresses.USDC).balanceOf(to);

        uint256 usdcOut = _contraction(id, holder, exitF, to);

        assertEq(usdcOut, expectedOptR / 1e12, "usdcOut is Delta^opt_R floored to 6dp");
        assertEq(
            IERC20(Addresses.USDC).balanceOf(to) - toBalanceBefore, usdcOut, "the recipient's USDC rose by usdcOut"
        );
    }

    /// @notice `ft.totalSupply()` falls by exactly `Delta^opt_R * P_R`, NOT by `exitF` --
    /// canon's own correction against `vfe-maths` §4.2 (`:355`), which double-counts the
    /// swap leg because `Delta^swap_F` lands inside `Y_F`, still part of `S_F`.
    /// @dev Production change this catches: burning `exitF - refund` (or `exitF`) instead
    /// of `Delta^opt_R * P_R` alone -- proven by mutation in Step 5 of the task report.
    function test_contraction_burnsOnlyTheExercisedFiat() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        uint256 exitF = ftOut / 2;

        uint256 expectedOptR = _optR(id, exitF);
        uint256 rate = meta.pR(id);
        uint256 expectedBurn = Math.mulDiv(expectedOptR, rate, 1e18);
        MetaVifi.Currency memory c = meta.currency(id);
        uint256 supplyBefore = c.ft.totalSupply();

        _contraction(id, holder, exitF, holder);

        uint256 burned = supplyBefore - c.ft.totalSupply();
        assertEq(burned, expectedBurn, "exactly Delta^opt_R * P_R left supply");
        assertLt(burned, exitF, "strictly less than the whole exit commitment (the swap leg stayed in supply)");
    }

    /// @notice `Delta^ref_F` is Definition 7's whole point: zero at the mathematical
    /// optimum -- and whatever fixed point leaves of that zero must be RETURNED to the
    /// user rather than kept.
    /// @dev THE TOLERANCE IS `1e8` OF A WAD QUANTITY, NOT "a couple of raw units", and the
    /// difference is measured, not guessed. `ExitMath.optimalR`'s own floor residue is a
    /// few hundred wei at most (its docblock: "under 1 wei of WAD" per `mulDiv`/`sqrt`
    /// step) -- the dominant term is v4's real exact-output swap, whose `fIn` differs from
    /// the continuous formula `Y_F*optR/(X_R-optR)` by the same Q96 sqrt-price rounding
    /// `Router.t.sol` measured on a *different* swap (27,992 wei on a ~6.5e22 result,
    /// 1.53e-13 relative -- that file settled on `1e8` for exactly this reason). Measured
    /// here on this fixture: a **100,624 wei** refund against `exitF = 6.94e24`, i.e.
    /// 1.45e-20 relative -- the residue of the SAME v4 mechanism, on a different swap, of
    /// the same order. `1e8` keeps ~1,000x headroom over that measurement while remaining
    /// 16 orders of magnitude under `exitF` itself, so a real double-count (which would be
    /// off by a fraction of `exitF`, not a fraction of a WAD unit) is still caught cold.
    /// @dev Production change this catches: deleting the refund transfer leaves it stranded
    /// on `address(meta)` forever, which this test also confirms by checking the core's own
    /// FT balance is exactly what it was before the call (its unrelated parked `Z_F`), not
    /// that plus the undelivered refund.
    function test_contraction_refundsNothingMaterial() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        address to = makeAddr("to");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        uint256 exitF = ftOut / 2;
        MetaVifi.Currency memory c = meta.currency(id);
        uint256 zFBefore = c.zF;

        _contraction(id, holder, exitF, to);

        uint256 refund = c.ft.balanceOf(to);
        emit log_named_uint("exitF", exitF);
        emit log_named_uint("refund (raw WAD units)", refund);
        assertLe(refund, 1e8, "the refund is negligible relative to exitF -- v4's own rounding, not a bug");
        assertEq(c.ft.balanceOf(address(meta)), zFBefore, "the refund did not stay behind on the core");
        assertEq(c.ft.balanceOf(address(router)), 0, "nor did it get paid to the router instead of the user");
    }

    /// @notice The R-location invariant, `S_R = X_R + Z_R` (`core-maths.md:150`), asserted
    /// over REAL balances -- `contraction` is the second, opposite-direction operation that
    /// moves R between its two locations (ledger ruling D1), mirroring
    /// `test_expansion_holdsTheRLocationInvariant` exactly.
    function test_contraction_holdsTheRLocationInvariant() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);

        _contraction(id, holder, ftOut / 2, holder);

        MetaVifi.Currency memory c = meta.currency(id);
        uint256 pooled = c.rt.balanceOf(Addresses.POOL_MANAGER);
        assertEq(c.rt.totalSupply(), pooled + c.zR, "S_R = X_R + Z_R over real balances");
        assertEq(c.rt.balanceOf(address(meta)), c.zR, "the core holds exactly Z_R");
        assertEq(c.rt.balanceOf(address(router)), 0, "the router holds no R at rest (D5)");
    }

    /// @notice A contraction succeeds, and pays correctly, while the float is sitting in
    /// sUSDS (M2c) -- ruling D2. The friction the venue round trip keeps lands on `aU`,
    /// never on the currency's own escrow.
    /// @dev Deploys `_idle()`, the LIVE idle balance, rather than a fixed literal: a fixed
    /// amount under the true idle balance would leave idle USDC behind and make `_fund` a
    /// no-op, which is exactly the mistake the brief warns already shipped once.
    function test_contraction_paysWhileTheFloatIsDeployed() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        address to = makeAddr("to");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        uint256 exitF = ftOut / 2;

        meta.deployIdle(_idle());
        assertEq(_idle(), 0, "every idle dollar is deployed before the contraction");

        uint256 aUBefore = meta.aU();
        uint256 backingBefore = _idle() + meta.aycValue();

        uint256 usdcOut = _contraction(id, holder, exitF, to);

        assertGt(usdcOut, 0, "the contraction produced a real payment");
        assertEq(IERC20(Addresses.USDC).balanceOf(to), usdcOut, "and it actually reached the recipient");

        uint256 backingAfter = _idle() + meta.aycValue();
        uint256 lost = backingBefore - usdcOut - backingAfter;
        uint256 charged = aUBefore - meta.aU();
        assertEq(charged, lost, "the float absorbed exactly what the venue's round trip kept, no more");
    }

    /// @notice Canon's Proposition 5 (`core-maths.md:361`): every contraction leaves the
    /// protocol rate unchanged. This is the property the whole quadratic exists to deliver.
    function test_contraction_isRateNeutral() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        uint256 pRBefore = meta.pR(id);

        _contraction(id, holder, ftOut / 2, holder);

        assertApproxEqAbs(meta.pR(id), pRBefore, 2, "P_R' = P_R, within fixed-point rounding");
    }

    /// @notice `onlyRouter` refuses a caller that is not the bound router, by the named
    /// selector -- `contraction`'s mirror of `test_expansion_refusesANonRouterCaller`. The
    /// modifier runs before the body, so no FT funding or approval is needed for this
    /// revert to fire.
    function test_contraction_refusesANonRouterCaller() public {
        bytes32 id = _createNgn();
        vm.prank(lp); // the float strategy, and not the router
        vm.expectRevert(MetaVifi.NotRouter.selector);
        meta.contraction(id, 1e18, lp);
    }

    /// @dev A currency with `provision = 1e6` (1 USDC) lands its vpAMM position at
    /// `L ~= sqrt(X_R*Y_F) ~ 4.08e18` -- verified below -- comfortably under the
    /// `L ~ 9.2e18` threshold task 4a's review derived (`review-4a-report.md`): the sqrt-price
    /// step needed to exhaust `int128` on `amountCalculated` only reaches
    /// `sqrtPriceLimitX96` (a genuine short fill) below that line; above it,
    /// `SafeCastOverflow` fires first and `IncompleteFill` is unreachable, which is exactly
    /// what task 4a's own fixture (`L ~ 4.1e23`) proved.
    uint256 internal constant PARTIAL_FILL_PROVISION = 1e6;

    /// @dev The exit fiat that drives `ExitMath.optimalR` to within single-digit wei of
    /// `xR` on THIS pool -- measured, not guessed (see the task report's Decisions
    /// section for the sweep). `Y_F*x/(X_R-x)` diverges so fast approaching the pole that
    /// getting within a few wei of a ~5e17-wei `X_R` costs on the order of 1e37-1e38 of
    /// committed fiat, dwarfing anything a real `expansion` could fund without an even larger
    /// forward swap on the SAME thin pool tripping its own `IncompleteFill` first.
    uint256 internal constant PARTIAL_FILL_EXIT_F = 1e38;

    function _createPartialFillCurrency() internal returns (bytes32) {
        _fillFloat(GENESIS_FLOAT);
        return _createCurrency("vGHS", PARTIAL_FILL_PROVISION); // standard PREMIUM/BUFFER
    }

    /// @dev A big bare mint via the test harness (never touches the pool) parks at least
    /// `PARTIAL_FILL_EXIT_F` of FT directly on the core, at the SAME `O_R` ratio genesis
    /// minted at -- so, unlike a bare `ft.mint`, it leaves `pR(id)` exactly where it was.
    /// Sized with slack and a floor-rounding margin rather than solved exactly.
    function _fundCoreWithFt(bytes32 id, uint256 amount) internal {
        uint256 oR = meta.oR(id);
        uint256 usdcIn = Math.mulDiv(amount, 1e6, oR) * 2 + 1_000_000;
        fundUSDC(address(router), usdcIn);
        vm.startPrank(address(router));
        IERC20(Addresses.USDC).approve(address(meta), usdcIn);
        meta.exposed_mint(id, usdcIn);
        vm.stopPrank();
    }

    /// @dev Reads the router's OWN short-fill numbers off a throwaway snapshot, the same
    /// "probe the pool, then replay for real" shape `Router.t.sol`'s
    /// `test_swapFForRExactOut_refusesAboveMaxFIn` uses for `MaxFInExceeded` -- the
    /// alternative to hardcoding a v4-internal number nothing else in this file computes.
    /// Reverts the probe's own state before returning, so the caller replays from a clean
    /// pool.
    function _probeIncompleteFill(bytes32 id, uint256 rOut) internal returns (uint256 filled, uint256 requested) {
        uint256 snap = vm.snapshotState();
        // `contraction` would hold this much FT by the time it calls the swap (it pulls
        // `exitF` off the holder first); the probe needs the same balance to reach the
        // SAME failure, not `ERC20InsufficientBalance` on the way there.
        _fundCoreWithFt(id, PARTIAL_FILL_EXIT_F);
        MetaVifi.Currency memory c = meta.currency(id);
        vm.prank(address(meta));
        IERC20(address(c.ft)).approve(address(router), type(uint256).max);

        vm.prank(address(meta));
        try router.swapFForRExactOut(id, rOut, type(uint256).max) returns (uint256) {
            revert("probe: expected a partial fill, the swap filled completely");
        } catch (bytes memory reason) {
            bytes4 selector;
            // forge-lint: disable-next-line(unsafe-typecast) , decoding a known 68-byte
            // custom-error payload (4-byte selector + two uint256 words) into its parts
            assembly {
                selector := mload(add(reason, 0x20))
                filled := mload(add(reason, 0x24))
                requested := mload(add(reason, 0x44))
            }
            require(selector == ViFiRouter.IncompleteFill.selector, "probe: reverted for a different reason");
        }
        vm.revertToState(snap);
    }

    /// @notice `ViFiRouter.IncompleteFill` -- the guard task 4a's review proved real but
    /// could not reach at the standard fixture's liquidity (`L ~ 4.1e23`, where
    /// `SafeCastOverflow` fires first). It IS reachable below `L ~ 9.2e18`, which a
    /// small-`provision` currency genuinely produces (review-4a-report.md's own estimate:
    /// "a currency provisioned at ~1 USDC lands at L ~= 4e18").
    /// @dev The MECHANISM is genuine: this is the same `swapFForRExactOut` executed against
    /// the same real pool a direct router call would hit, and `contraction`'s own `optR`
    /// selection is what lands `rOut` in the short-fill window -- nothing about the swap
    /// itself is mocked, stubbed, or short-circuited.
    /// @dev TWO THINGS ABOUT THE SETUP ARE NOT PRODUCTION-REACHABLE, and are recorded here
    /// rather than left implicit (round-1 review finding 4).
    ///
    /// (1) THE DELIVERY. `_fundCoreWithFt` parks FT on the core via a real bare mint
    /// (`_mint`, driven through the test harness's `exposed_mint`) -- correctly accounted,
    /// `pR`-preserving, no fabrication there -- but `_mint` has no recipient argument, and no
    /// protocol function sweeps the core's own parked `Z_F` to an external address the way
    /// this test's `vm.prank(address(meta))` transfer does. `expansion` is the only
    /// production function that pays FT out, and only against a matching fresh mint. There
    /// is today no protocol-native way to get this much FT onto the router without also
    /// fabricating the delivery step; using the core's own privileged transfer is the
    /// smallest available fabrication (it moves real, correctly-minted tokens the core
    /// legitimately holds, custody only), not a shortcut around the swap itself.
    ///
    /// (2) THE SCALE IS NOT PHYSICAL, and -- checked this round -- neither is the smaller
    /// number a genuinely-circulating exit could ever reach. A binary search against this
    /// exact fixture found `ExerciseShortfall` (a DIFFERENT, smaller divergence than
    /// `IncompleteFill` needs) only starts at `exitF ~= 7.07 * W_F` (~29.68 * Y_F) --
    /// already past what any real exit can commit, since no holder can hold more FT than
    /// the currency's whole circulating `W_F`. Reaching the FAR TIGHTER `IncompleteFill`
    /// window (`optR` within single-digit wei of `X_R`, against `ExerciseShortfall`'s
    /// looser bound) costs orders of magnitude more still (`PARTIAL_FILL_EXIT_F = 1e38`
    /// against this currency's `W_F ~= 1.4e20`, i.e. ~7e17 times circulating supply). This
    /// is not a scale this implementation chose and could have chosen smaller: it is set by
    /// how fast `Y_F*x/(X_R-x)` diverges approaching the pole, the same mechanism canon's
    /// own Definition 7 is built on. Confirmed separately that deepening the pool closes
    /// the window almost immediately rather than widening it: `provision` at 100x this
    /// fixture's (1e8) already puts `ExerciseShortfall` out of reach of a holder funded
    /// with a further ~1e13x more FT than used here, and the standard fixture
    /// (`provision = 100_000e6`) hits `SafeCastOverflow` at `exitF ~= 1.8e38` with NO
    /// `ExerciseShortfall` window found anywhere below it.
    ///
    /// Repeated real `expansion` calls cannot substitute for either fabrication: each swaps
    /// its whole minted R leg forward through this SAME thin pool, growing `X_R` in
    /// lock-step with the FT it mints (`Delta_F/Delta_R = O_R`, the genesis ratio itself),
    /// so the reachable fraction of `X_R` converges to a fixed ceiling well short of what
    /// `IncompleteFill` needs regardless of round count (measured: six escalating rounds
    /// converged near 99%, never closer -- see the task report's Decisions section).
    /// @dev `_mint` (via the harness), NOT a bare `ft.mint`, is what supplies the FT
    /// `_fundCoreWithFt` parks: a bare `ft.mint` raises `ft.totalSupply()` without
    /// `rt.totalSupply()`, corrupting `pR(id)` and making `contraction`'s own `optR`
    /// selection disagree with the one probed below (measured: it did, landing on
    /// `ExerciseShortfall` instead of `IncompleteFill`). `_mint` mints both legs at the SAME
    /// `O_R` genesis ratio, so `pR` -- and therefore `optR` -- is exactly what it was before
    /// the fixture touched it.
    function test_contraction_refusesAPartialFill() public {
        bytes32 id = _createPartialFillCurrency();
        (uint256 xR, uint256 yF) = _reserves(id);
        uint256 optR = ExitMath.optimalR(PARTIAL_FILL_EXIT_F, xR, yF, meta.pR(id));
        assertLt(
            Math.sqrt(xR * yF), 9.2e18, "this pool's own L sits under the threshold that makes IncompleteFill reachable"
        );
        assertLt(xR - optR, 10, "the quadratic lands within single-digit wei of xR -- the genuine partial-fill regime");

        (uint256 filled, uint256 requested) = _probeIncompleteFill(id, optR);

        address recipient = makeAddr("recipient");
        _fundCoreWithFt(id, PARTIAL_FILL_EXIT_F);
        MetaVifi.Currency memory c = meta.currency(id);
        vm.prank(address(meta));
        IERC20(address(c.ft)).transfer(address(router), PARTIAL_FILL_EXIT_F);
        vm.prank(address(router));
        IERC20(address(c.ft)).approve(address(meta), PARTIAL_FILL_EXIT_F);

        vm.prank(address(router));
        vm.expectRevert(abi.encodeWithSelector(ViFiRouter.IncompleteFill.selector, filled, requested));
        meta.contraction(id, PARTIAL_FILL_EXIT_F, recipient);
    }
}
