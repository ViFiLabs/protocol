// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {aycValueOf, aycFrozenHeldOf} from "test/utils/AycViews.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {TestSwapper, ReentrantCoreCaller} from "./TestSwapper.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {VARQLib} from "src/lib/VARQLib.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {HookMiner} from "v4-periphery/test/shared/HookMiner.sol";

/// @notice `MetaVifi.contraction`, canon's P2 exit (`core-maths.md:294` Definition 7,
/// `:345-351`) -- the mirror of `Expansion.t.sol`'s entry: a holder buys back R from the vpAMM
/// with part of their committed fiat, exercises it against the rest at `P_R`, and is paid
/// the redeemed dollars.
/// @dev The fixture is `Expansion.t.sol`'s, extended: a contraction needs a holder with fiat,
/// so every test runs an `expansion` first and exits part of what it produced.
abstract contract ContractionFixture is ForkFixture {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    /// @dev Mirrors `Ayc.t.sol`'s ceiling exactly -- see that file for the rationale.
    uint256 internal constant MAX_GAIN_BPS = 2_000;

    MetaVifiHarness internal meta;
    ViFiFactory internal factory;
    ssAMMHook internal hook;
    TestSwapper internal router;
    ERC4626Adapter internal adapter;
    address internal rateSource;

    // Mirrors Expansion.t.sol's genesis sizing exactly.
    // Doubled from 100k when the airlock split landed: genesis commits the WHOLE provision
    // now -- `(1-zeta)` to escrow and `zeta` to the hub -- so a 100k float against a 100k
    // provision leaves `A_U` at zero, with nothing to absorb the venue's friction. The
    // provision is preserved because the exit quadratic's measured residues below are
    // properties of THIS pool's construction.
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant EXPAND_IN = 10_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    function setUp() public virtual override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedHarness(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        meta.setVault(lp);
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(address(adapter), DataTypes.AdmissionParams(type(uint256).max, MAX_GAIN_BPS, 21 days, 7 days));
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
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
        return _createCurrency("NGN", PROVISION);
    }

    /// @dev One mined hook per currency: `BaseCustomCurve` binds a single `PoolKey`, so a
    /// second currency cannot reuse the first's. `hook` keeps the most recent.
    function _createCurrency(string memory currencyName, uint256 provision) internal returns (bytes32) {
        return _createCurrency(currencyName, provision, PREMIUM);
    }

    /// @dev Genesis opens the vpAMM at `rho = I_R`, so `premium` sets the pool's opening price.
    function _createCurrency(string memory currencyName, uint256 provision, uint256 premium)
        internal
        returns (bytes32)
    {
        hook = _deployHookFor(SSAMM_A);
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: currencyName,
                rwaFiat: Addresses.CNGN,
                rateSource: _rateSourceFor(currencyName, rateSource),
                issuer: issuer,
                provision: provision,
                premium: premium,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev Drives `expansion` inside the swapper's lock, mirroring `Expansion.t.sol`'s `_expansion`
    /// exactly -- this is how every test below gets a holder with fiat to exit.
    function _expansion(bytes32 id, uint256 usdcIn, address to) internal returns (uint256 ftOut) {
        fundUSDC(address(router), usdcIn);
        ftOut = router.expansion(id, usdcIn, to);
    }

    /// @dev Moves `exitF` of the holder's FT onto the swapper, which pays it to the core in
    /// `varqCallback`.
    function _fundRouterWithFt(DataTypes.Currency memory c, address from, uint256 exitF) internal {
        vm.prank(from);
        c.ft.transfer(address(router), exitF);
    }

    /// @dev Drives `contraction` inside the swapper's lock, `_expansion`'s shape for the opposite
    /// leg.
    function _contraction(bytes32 id, address holder, uint256 exitF, address to) internal returns (uint256 usdcOut) {
        DataTypes.Currency memory c = meta.currency(id);
        _fundRouterWithFt(c, holder, exitF);
        usdcOut = router.contraction(id, exitF, to);
    }

    function _idle() internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(meta));
    }

    /// @dev Independent of `CoreLib.curveReserves`: reads the vpAMM position's virtual reserves
    /// (`L/sqrtP`, `L*sqrtP`) off the pool's own `slot0` and the position's liquidity, so a test
    /// predicting `contraction`'s output off this is checking the contract's arithmetic against
    /// the pool's real state, not against a mocked stand-in for it.
    function _reserves(bytes32 id) internal view returns (uint256 xR, uint256 yF) {
        DataTypes.Currency memory c = meta.currency(id);
        int24 lower = TickMath.minUsableTick(c.vpammKey.tickSpacing);
        int24 upper = TickMath.maxUsableTick(c.vpammKey.tickSpacing);
        PoolId pid = c.vpammKey.toId();
        IPoolManager pm = IPoolManager(Addresses.POOL_MANAGER);
        (uint160 sqrtPriceX96,,,) = pm.getSlot0(pid);
        (uint128 liq,,) = pm.getPositionInfo(pid, address(meta), lower, upper, bytes32(0));
        uint256 amt0 = Math.mulDiv(liq, 1 << 96, sqrtPriceX96);
        uint256 amt1 = Math.mulDiv(liq, sqrtPriceX96, 1 << 96);
        (yF, xR) = c.ftIsCurrency0 ? (amt0, amt1) : (amt1, amt0);
    }

    /// @dev The exact value `contraction` is supposed to compute, read independently off the
    /// live pool and supply ratio right before the call -- `ExitMath.optimalR` itself is
    /// pure, so calling it here is not calling into the production contract, only its
    /// (separately, differentially tested) math library.
    function _optR(bytes32 id, uint256 exitF) internal view returns (uint256) {
        (uint256 xR, uint256 yF) = _reserves(id);
        return ExitMath.optimalR(exitF, xR, yF, _pR(meta, id));
    }
}

contract ContractionTest is ContractionFixture {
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
    /// of `Delta^opt_R * P_R` alone -- proven by mutation.
    function test_contraction_burnsOnlyTheExercisedFiat() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        uint256 exitF = ftOut / 2;

        uint256 expectedOptR = _optR(id, exitF);
        uint256 rate = _pR(meta, id);
        uint256 expectedBurn = Math.mulDiv(expectedOptR, rate, 1e18);
        DataTypes.Currency memory c = meta.currency(id);
        uint256 supplyBefore = c.ft.totalSupply();

        _contraction(id, holder, exitF, holder);

        uint256 burned = supplyBefore - c.ft.totalSupply();
        assertEq(burned, expectedBurn, "exactly Delta^opt_R * P_R left supply");
        assertLt(burned, exitF, "strictly less than the whole exit commitment (the swap leg stayed in supply)");
    }

    /// @notice `Delta^ref_F` is Definition 7's whole point: zero at the mathematical optimum, and
    /// whatever fixed point leaves of that zero sweeps to `Z_F` (D111, canon core-maths `:371`).
    /// Nothing is refunded to the recipient.
    /// @dev THE TOLERANCE IS `1e8` OF A WAD QUANTITY, NOT "a couple of raw units", and the
    /// difference is measured, not guessed. The dominant term is v4's real exact-output swap,
    /// whose `fIn` differs from the continuous formula `Y_F*optR/(X_R-optR)` by Q96 sqrt-price
    /// rounding. Measured here before D111: a **100,624 wei** leftover against `exitF = 6.94e24`.
    /// `1e8` keeps ~1,000x headroom over that while staying 16 orders of magnitude under `exitF`.
    /// @dev Production change this catches: dropping the sweep strands the leftover on the core
    /// outside `Z_F`, so the core's balance would exceed the book it claims.
    function test_contraction_sweepsTheLeftoverToZF() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        address to = makeAddr("to");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        uint256 exitF = ftOut / 2;
        DataTypes.Currency memory c = meta.currency(id);
        uint256 zFBefore = c.zF;

        _contraction(id, holder, exitF, to);

        uint256 swept = meta.currency(id).zF - zFBefore;
        emit log_named_uint("exitF", exitF);
        emit log_named_uint("swept to Z_F (raw WAD units)", swept);
        assertLe(swept, 1e8, "the leftover is negligible relative to exitF: v4's own rounding, not a bug");
        assertEq(c.ft.balanceOf(to), 0, "no FT refund to the recipient");
        assertEq(c.ft.balanceOf(address(meta)), meta.currency(id).zF, "the core holds exactly the book it claims");
        assertEq(c.ft.balanceOf(address(router)), 0, "and the swapper paid all of it");
    }

    /// @notice An exact-in exit clears its exercise whichever side of one F the vpAMM prices R.
    /// @dev Regression for Base Sepolia TTD (2026-10-23): the quadratic was solved on the
    /// position's real amounts while the swap priced on its virtual reserves, so below
    /// `rho = 1` the buy-back cost a few wei more than predicted and the exit reverted
    /// `ExerciseShortfall`. Genesis opens at `rho = I_R`, so the premium sets the side. Before
    /// the fix, the three sub-one premiums revert on a scattering of these sizes.
    function test_contraction_exactInClearsTheExerciseAtAnyRho() public {
        uint256[4] memory premiums = [uint256(0.25e18), 0.5e18, 0.9e18, 1.5e18];
        address holder = makeAddr("holder");
        for (uint256 i = 0; i < premiums.length; i++) {
            _fillFloat(GENESIS_FLOAT);
            bytes32 id = _createCurrency(string.concat("RHO", vm.toString(i)), PROVISION, premiums[i]);
            uint256 ftOut;
            for (uint256 k = 0; k < 8; k++) {
                ftOut += _expansion(id, 20_000e6, holder);
            }
            for (uint256 j = 1; j <= 60; j++) {
                assertGt(_contraction(id, holder, ftOut * j / 2_000 + j * 1e15, holder), 0, "the exit pays");
            }
        }
    }

    /// @notice The R-location invariant, `S_R = X_R + Z_R` (`core-maths.md:150`), asserted
    /// over REAL balances -- `contraction` is the second, opposite-direction operation that
    /// moves R between its two locations, mirroring
    /// `test_expansion_holdsTheRLocationInvariant` exactly.
    function test_contraction_holdsTheRLocationInvariant() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);

        _contraction(id, holder, ftOut / 2, holder);

        DataTypes.Currency memory c = meta.currency(id);
        uint256 pooled = c.rt.balanceOf(Addresses.POOL_MANAGER);
        assertEq(c.rt.totalSupply(), pooled + c.zR, "S_R = X_R + Z_R over real balances");
        assertEq(c.xR, pooled, "_settleR: the X_R ledger is the pool's real holding");
        assertEq(c.rt.balanceOf(address(meta)), c.zR, "the core holds exactly Z_R");
        assertEq(c.rt.balanceOf(address(router)), 0, "the router holds no R at rest");
    }

    /// @notice The fiat-location P step (#81): `contraction` writes `zF`, so it refuses to
    /// finish while the core holds less fiat than `Z_F` books.
    /// @dev Production change this catches: deleting the fiat clause from the shared P step, or
    /// a door that writes `zF` without running it.
    function test_contraction_revertsWhenTheCoreHoldsLessFiatThanZF() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        _leakOneUnitPastZF(id);

        DataTypes.Currency memory c = meta.currency(id);
        _fundRouterWithFt(c, holder, ftOut / 2);
        try router.contraction(id, ftOut / 2, holder) {
            fail("contraction finished over a short parked fiat book");
        } catch (bytes memory reason) {
            _assertOneUnitShort(reason);
        }
    }

    /// @notice `expansion`'s half of the same P step: its swap leg credits `zF` and its payout
    /// debits it, so a missing unit of parked fiat refuses the entry too.
    function test_expansion_revertsWhenTheCoreHoldsLessFiatThanZF() public {
        bytes32 id = _createNgn();
        _leakOneUnitPastZF(id);

        fundUSDC(address(router), EXPAND_IN);
        try router.expansion(id, EXPAND_IN, makeAddr("user")) {
            fail("expansion finished over a short parked fiat book");
        } catch (bytes memory reason) {
            _assertOneUnitShort(reason);
        }
    }

    /// @dev Seeds the booking bug: moves out every unit of fiat the core holds above `zF`, plus
    /// one, so the book claims exactly one unit more than custody holds.
    function _leakOneUnitPastZF(bytes32 id) internal {
        DataTypes.Currency memory c = meta.currency(id);
        uint256 surplus = c.ft.balanceOf(address(meta)) - c.zF;
        vm.prank(address(meta));
        c.ft.transfer(makeAddr("sink"), surplus + 1);
    }

    /// @dev Both doors run inside the VARQ hook, so v4 wraps the refusal. Unwrapped, it must be
    /// the fiat clause, reporting custody exactly the seeded unit below the book.
    function _assertOneUnitShort(bytes memory reason) internal pure {
        bytes memory inner = _unwrapHookRevert(reason);
        assertEq(bytes4(inner), MetaVifi.FLocationInvariantViolated.selector, "the fiat clause fired");
        bytes memory args = new bytes(inner.length - 4);
        for (uint256 i = 0; i < args.length; i++) {
            args[i] = inner[i + 4];
        }
        (uint256 held, uint256 parked) = abi.decode(args, (uint256, uint256));
        assertEq(held + 1, parked, "custody is exactly the seeded unit short of Z_F");
    }

    /// @notice A contraction with every idle dollar in the venue pays in full (D110, amended
    /// 2026-09-27): the core withdraws exactly the shortfall, the venue position falls by it plus the
    /// round trip's friction, and that friction lands on `aU`, as `drawFloat` books it.
    /// @dev Deploys `_idle()`, the LIVE idle balance, rather than a fixed literal, so idle is
    /// exactly zero and the whole payout must come out of the venue.
    function test_contraction_paysWhileTheFloatIsDeployed() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        address to = makeAddr("to");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        uint256 exitF = ftOut / 2;

        meta.deployIdle(meta.adapters(0), _idle());
        assertEq(_idle(), 0, "every idle dollar is deployed before the contraction");
        uint256 expected = _optR(id, exitF) / 1e12;
        expected -= Math.mulDiv(expected, meta.currency(id).gamma, 1e18, Math.Rounding.Ceil);
        uint256 venueBefore = aycValueOf(meta);
        uint256 markedBefore = meta.aycMarked(address(adapter));
        uint256 aUBefore = meta.aU();

        uint256 usdcOut = _contraction(id, holder, exitF, to);

        uint256 friction = aUBefore - meta.aU();
        assertEq(usdcOut, expected, "the exit pays what the quadratic priced");
        assertEq(IERC20(Addresses.USDC).balanceOf(to), usdcOut, "and it reached the recipient");
        assertEq(_idle(), 0, "the core withdrew the shortfall and no more");
        assertEq(venueBefore - aycValueOf(meta), usdcOut + friction, "the venue fell by the payout plus friction");
        assertEq(markedBefore - meta.aycMarked(address(adapter)), usdcOut + friction, "the watermark followed it");
    }

    /// @notice Canon's Proposition 5 (`core-maths.md:361`): every contraction leaves the
    /// protocol rate unchanged. This is the property the whole quadratic exists to deliver.
    function test_contraction_isRateNeutral() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        uint256 pRBefore = _pR(meta, id);

        _contraction(id, holder, ftOut / 2, holder);

        assertApproxEqAbs(_pR(meta, id), pRBefore, 2, "P_R' = P_R, within fixed-point rounding");
    }

    /// @dev A currency with `provision = 1e6` (1 USDC) lands its vpAMM position at
    /// `L ~= sqrt(X_R*Y_F) ~ 4.08e18` -- verified below -- comfortably under the
    /// `L ~ 9.2e18` threshold: the sqrt-price
    /// step needed to exhaust `int128` on `amountCalculated` only reaches
    /// `sqrtPriceLimitX96` (a genuine short fill) below that line; above it,
    /// `SafeCastOverflow` fires first and `IncompleteFill` is unreachable, which is exactly
    /// what the standard fixture (`L ~ 4.1e23`) proves.
    uint256 internal constant PARTIAL_FILL_PROVISION = 1e6;

    /// @dev The exit fiat that drives `ExitMath.optimalR` to within single-digit wei of
    /// `xR` on THIS pool -- measured by a sweep, not guessed. `Y_F*x/(X_R-x)` diverges so fast
    /// approaching the pole that
    /// getting within a few wei of a ~5e17-wei `X_R` costs on the order of 1e37-1e38 of
    /// committed fiat, dwarfing anything a real `expansion` could fund without an even larger
    /// forward swap on the SAME thin pool tripping its own `IncompleteFill` first.
    uint256 internal constant PARTIAL_FILL_EXIT_F = 1e38;

    function _createPartialFillCurrency() internal returns (bytes32) {
        _fillFloat(GENESIS_FLOAT);
        return _createCurrency("GHS", PARTIAL_FILL_PROVISION); // standard PREMIUM/BUFFER
    }

    /// @dev A big bare mint via the test harness (never touches the pool) parks at least
    /// `PARTIAL_FILL_EXIT_F` of FT directly on the core, at the SAME `O_R` ratio genesis
    /// minted at -- so, unlike a bare `ft.mint`, it leaves `pR(id)` exactly where it was.
    /// Sized with slack and a floor-rounding margin rather than solved exactly.
    function _fundCoreWithFt(bytes32 id, uint256 amount) internal {
        uint256 oR = _oR(meta, id);
        uint256 usdcIn = Math.mulDiv(amount, 1e6, oR) * 2 + 1_000_000;
        fundUSDC(address(router), usdcIn);
        vm.startPrank(address(router));
        IERC20(Addresses.USDC).transfer(address(meta), usdcIn);
        meta.exposed_mint(id, usdcIn);
        vm.stopPrank();
    }

    /// @notice `VARQLib.IncompleteFill`: a guard that is real but unreachable at the
    /// standard fixture's liquidity (`L ~ 4.1e23`, where
    /// `SafeCastOverflow` fires first). It IS reachable below `L ~ 9.2e18`, which a
    /// small-`provision` currency genuinely produces: a currency provisioned at ~1 USDC
    /// lands at `L ~= 4e18`.
    /// @dev The MECHANISM is genuine: this is the same `swapFForRExactOut` executed against
    /// the same real pool, and `contraction`'s own `optR`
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
    /// converged near 99%, never closer).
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
        uint256 optR = ExitMath.optimalR(PARTIAL_FILL_EXIT_F, xR, yF, _pR(meta, id));
        assertLt(
            Math.sqrt(xR * yF), 9.2e18, "this pool's own L sits under the threshold that makes IncompleteFill reachable"
        );
        assertLt(xR - optR, 10, "the quadratic lands within single-digit wei of xR -- the genuine partial-fill regime");

        address recipient = makeAddr("recipient");
        _fundCoreWithFt(id, PARTIAL_FILL_EXIT_F);
        DataTypes.Currency memory c = meta.currency(id);
        vm.prank(address(meta));
        IERC20(address(c.ft)).transfer(address(router), PARTIAL_FILL_EXIT_F);

        // The short fill's own numbers are the pool's, so the selector is pinned and the
        // requested leg is checked off the revert data: it is the exit's own `optR`.
        try router.contraction(id, PARTIAL_FILL_EXIT_F, recipient) returns (uint256) {
            revert("expected a partial fill, the swap filled completely");
        } catch (bytes memory wrapped) {
            // The exit runs inside the VARQ pool's `beforeSwap`, so v4 wraps the core's revert.
            bytes memory reason = _unwrapHookRevert(wrapped);
            bytes4 selector;
            uint256 filled;
            uint256 requested;
            assembly {
                selector := mload(add(reason, 0x20))
                filled := mload(add(reason, 0x24))
                requested := mload(add(reason, 0x44))
            }
            assertEq(selector, VARQLib.IncompleteFill.selector, "the fill guard fired");
            assertEq(requested, optR, "for exactly the R the exit asked for");
            assertLt(filled, requested, "and the pool delivered less");
        }
    }

    function test_contraction_oneVenue_gas() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        meta.deployIdle(address(adapter), _idle());
        uint256 paid = _contraction(id, holder, ftOut / 2, holder);
        vm.snapshotGasLastCall("contraction one venue");
        assertGt(paid, 0);
    }

    function test_contraction_twoVenues_gas() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        SusdsAdapter sky = new SusdsAdapter(address(meta), 2_000);
        _listAboveTheRamp(meta, address(sky), DataTypes.AdmissionParams(OPEN_CAP, MAX_GAIN_BPS, 21 days, 7 days));
        meta.deployIdle(address(adapter), 1e6);
        meta.deployIdle(address(sky), _idle());
        uint256 paid = _contraction(id, holder, ftOut / 2, holder);
        vm.snapshotGasLastCall("contraction two venues");
        assertGt(paid, 1e6);
        assertEq(adapter.principal(), 0);
        assertGt(sky.principal(), 0);
    }

    function test_contraction_unreadableVenueDoesNotBlockPaymentFromAnother() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        FaultyAYCAdapter sibling = new FaultyAYCAdapter(address(meta), Addresses.USDC);
        _listAboveTheRamp(meta, address(sibling), DataTypes.AdmissionParams(OPEN_CAP, MAX_GAIN_BPS, 21 days, 7 days));
        meta.deployIdle(address(adapter), 1_000e6);
        meta.deployIdle(address(sibling), _idle());
        uint256 held = meta.aycMarked(address(adapter));
        vm.mockCallRevert(
            address(adapter.vault()), abi.encodeWithSelector(IERC4626.previewRedeem.selector), "unreadable vault"
        );
        uint256 paid = _contraction(id, holder, ftOut / 2, holder);
        assertGt(paid, 0);
        assertEq(IERC20(Addresses.USDC).balanceOf(holder), paid);
        assertEq(meta.aycMarked(address(adapter)), held);
        (, address[] memory failed,) = meta.aycStatus();
        assertEq(failed.length, 1);
        assertEq(failed[0], address(adapter));
    }

    /// @dev Contraction pays Fiat at `P_R` and never reads the AYC value, so a stale venue that
    /// holds value does not close it (PR #297 review, A3).
    function test_contraction_paysWhileAStaleVenueHoldsValue() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        FaultyAYCAdapter sibling = new FaultyAYCAdapter(address(meta), Addresses.USDC);
        _listAboveTheRamp(meta, address(sibling), DataTypes.AdmissionParams(OPEN_CAP, MAX_GAIN_BPS, 21 days, 7 days));
        meta.deployIdle(address(sibling), 1_000e6);
        uint256 held = meta.aycMarked(address(sibling));
        sibling.setPriceUpdatedAt(block.timestamp - 21 days - 1);
        assertEq(aycFrozenHeldOf(meta), held);

        uint256 paid = _contraction(id, holder, ftOut / 2, holder);

        assertGt(paid, 0);
        assertEq(IERC20(Addresses.USDC).balanceOf(holder), paid);
    }
}

/// @notice The vault seams refuse to answer from inside a swap callback (2026-10-08 audit
/// finding 1). A contraction books `S_U` down before its `varqCallback` and burns the R behind it
/// after, so `C_U`, and with it `nav()`, reads short by the whole exit there. `gamma` does not
/// price that state, because it never survives the transaction.
/// @dev The fixture binds a real `vifiUSDC` instead of `lp`, and fills the float through it.
contract ContractionReentryTest is ContractionFixture {
    VifiUSDC internal vault;
    ReentrantCoreCaller internal probe;

    function setUp() public override {
        ForkFixture.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedHarness(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        probe = new ReentrantCoreCaller(Addresses.POOL_MANAGER, address(meta));
        vault = new VifiUSDC(address(meta), Addresses.USDC, meta.governance(), 1 days, 2 days);
        meta.setVault(address(vault));
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(address(adapter), DataTypes.AdmissionParams(type(uint256).max, MAX_GAIN_BPS, 21 days, 7 days));
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
    }

    /// @dev The float comes in through the vault, so `lp` holds every share.
    function _createThroughVault() internal returns (bytes32) {
        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), GENESIS_FLOAT);
        vault.deposit(GENESIS_FLOAT, lp);
        vm.stopPrank();
        return _createCurrency("NGN", PROVISION);
    }

    /// @dev Contracts `exitF` of `holder`'s fiat through the probe, armed with `call` on `target`.
    function _probedContraction(bytes32 id, address holder, uint256 exitF, address target, bytes memory call) internal {
        DataTypes.Currency memory c = meta.currency(id);
        vm.prank(holder);
        c.ft.transfer(address(probe), exitF);
        probe.arm(target, call);
        probe.contract_(id, -int256(exitF), holder);
        assertTrue(probe.reentered(), "the probe ran inside the callback");
    }

    function _assertRefused(string memory what) internal view {
        assertFalse(probe.succeeded(), what);
        assertEq(
            probe.returned(),
            abi.encodeWithSelector(ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector),
            what
        );
    }

    /// @notice Each seam `vifiUSDC` crosses refuses from inside the contraction callback: the two
    /// reads it prices on, and the three float doors it moves the reservation and the purse with.
    function test_contraction_vaultSeamsRefuseInsideTheCallback() public {
        bytes32 id = _createThroughVault();
        address holder = makeAddr("holder");
        uint256 slice = _expansion(id, EXPAND_IN, holder) / 10;
        bytes[5] memory calls = [
            abi.encodeCall(MetaVifi.nav, ()),
            abi.encodeCall(MetaVifi.vaultLiquidity, ()),
            abi.encodeCall(MetaVifi.reserveFloat, (1)),
            abi.encodeCall(MetaVifi.releaseFloat, (0)),
            abi.encodeCall(MetaVifi.accrueManagerFee, (0))
        ];
        for (uint256 i = 0; i < calls.length; i++) {
            _probedContraction(id, holder, slice, address(meta), calls[i]);
            _assertRefused("the core refuses the seam mid-swap");
        }
    }

    /// @notice The attack itself: a redeemer strikes the epoch from inside the callback, where
    /// `nav()` reads short by the exit. It reverts, and the same strike after the swap prices at
    /// rest.
    function test_contraction_aStrikeInsideTheCallbackReverts() public {
        bytes32 id = _createThroughVault();
        address holder = makeAddr("holder");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        uint256 batch = vault.balanceOf(lp) / 10;
        vm.prank(lp);
        vault.requestRedeem(batch, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);

        _probedContraction(id, holder, ftOut / 2, address(vault), abi.encodeCall(VifiUSDC.fulfillEpoch, ()));
        _assertRefused("the strike cannot read the mid-swap NAV");

        uint256 atRest = vault.sharePrice();
        vault.fulfillEpoch();
        (,,, uint256 price,,) = vault.epochAt(1);
        assertApproxEqRel(price, atRest, 1e12, "struck at the resting price");
    }
}
