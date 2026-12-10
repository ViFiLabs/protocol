// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";

import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";

import {aycValueOf, aycFrozenHeldOf, deployableIdleOf, idleFloorOf} from "test/utils/AycViews.sol";

import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";

import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";

import {DataTypes} from "src/utils/DataTypes.sol";

import {ForkFixture} from "./ForkFixture.sol";

import {Addresses} from "script/helpers/Addresses.sol";

import {MetaVifi} from "src/MetaVifi.sol";

import {MetaVifiHarness} from "./MetaVifiHarness.sol";

import {ViFiFactory} from "src/ViFiFactory.sol";

import {TestSwapper, ReentrantCoreCaller} from "./TestSwapper.sol";

import {VifiUSDC} from "src/vault/VifiUSDC.sol";

import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";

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
import {Errors} from "src/utils/Errors.sol";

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
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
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

    /// @dev What the exact-in exit really buys back and exercises: the root floored to whole dollars of
    /// redemption token, one wei under it, so the pool's rounding never eats the exercise's fiat.
    function _boughtR(bytes32 id, uint256 exitF) internal view returns (uint256 optR) {
        optR = _optR(id, exitF);
        if (optR > 0) optR = ((optR - 1) / 1e12) * 1e12;
    }
}

contract ContractionTest is ContractionFixture {
    /// @notice `usdcOut` equals the whole dollars of `Delta^opt_R` bought back, with no fee, and the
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

        uint256 expectedOptR = _boughtR(id, exitF);
        uint256 toBalanceBefore = IERC20(Addresses.USDC).balanceOf(to);

        uint256 usdcOut = _contraction(id, holder, exitF, to);

        assertEq(usdcOut, expectedOptR / 1e12, "usdcOut is the bought R in whole dollars");
        assertEq(
            IERC20(Addresses.USDC).balanceOf(to) - toBalanceBefore, usdcOut, "the recipient's USDC rose by usdcOut"
        );
    }

    /// @notice `ft.totalSupply()` falls by exactly the bought `Delta^opt_R * P_R`, NOT by `exitF` --
    /// canon's own correction against `vfe-maths` §4.2 (`:355`), which double-counts the
    /// swap leg because `Delta^swap_F` lands inside `Y_F`, still part of `S_F`.
    /// @dev The bought R is the root floored to whole dollars, one wei under it.
    /// @dev Production change this catches: burning `exitF - refund` (or `exitF`) instead
    /// of `Delta^opt_R * P_R` alone -- proven by mutation.
    function test_contraction_burnsOnlyTheExercisedFiat() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        uint256 exitF = ftOut / 2;

        uint256 expectedOptR = _boughtR(id, exitF);
        uint256 rate = _pR(meta, id);
        uint256 expectedBurn = Math.mulDiv(expectedOptR, rate, 1e18);
        DataTypes.Currency memory c = meta.currency(id);
        uint256 supplyBefore = c.ft.totalSupply();

        _contraction(id, holder, exitF, holder);

        uint256 burned = supplyBefore - c.ft.totalSupply();
        assertEq(burned, expectedBurn, "exactly the bought Delta^opt_R * P_R left supply");
        assertLt(burned, exitF, "strictly less than the whole exit commitment (the swap leg stayed in supply)");
    }

    /// @notice The exact-in exit buys back whole dollars of redemption token, one wei under the root,
    /// and burns exactly that much of it.
    /// @dev Production change this catches: sizing the buy-back on the unfloored root, which leaves the
    /// pool's rounding no room.
    function test_contraction_buysBackWholeDollarsOneWeiUnderTheRoot() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        uint256 exitF = _expansion(id, EXPAND_IN, holder) / 2;
        uint256 root = _optR(id, exitF);
        uint256 supplyBefore = meta.currency(id).rt.totalSupply();

        _contraction(id, holder, exitF, holder);

        uint256 bought = supplyBefore - meta.currency(id).rt.totalSupply();
        assertEq(bought % 1e12, 0, "whole dollars of redemption token");
        assertLt(bought, root, "strictly under the root");
        assertGe(bought + 1e12, root, "and under it by less than one dollar");
    }

    /// @notice `Delta^ref_F` is Definition 7's whole point: zero at the mathematical optimum, and
    /// whatever fixed point leaves of that zero sweeps to `Z_F` (D111, canon core-maths `:371`).
    /// Nothing is refunded to the recipient.
    /// @dev THE TOLERANCE IS `1e8` OF A WAD QUANTITY, NOT "a couple of raw units", and the
    /// difference is measured, not guessed. The dominant term is v4's real exact-output swap,
    /// whose `fIn` differs from the continuous formula `Y_F*optR/(X_R-optR)` by Q96 sqrt-price
    /// rounding. Measured here before D111: a **100,624 wei** leftover against `exitF = 6.94e24`.
    /// `1e8` keeps ~1,000x headroom over that while staying 16 orders of magnitude under `exitF`.
    /// @dev The whole-dollar buy-back leaves under one dollar of redemption token unbought, and each of
    /// those 1e12 wei is worth the pool's price plus `P_R` in fiat that parks instead: the swap would
    /// have cost the price, and the exercise the rate. So the bound adds
    /// `1e12 * (rho + P_R) / 1e18` to the `1e8` above, read off the post-exit price, which is the
    /// dearer one.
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
        uint256 unboughtWorth = Math.mulDiv(1e12, _rho(meta, id) + _pR(meta, id), 1e18);
        assertLe(
            swept,
            1e8 + unboughtWorth,
            "the leftover is v4's own rounding plus the sub-dollar R left unbought, negligible next to exitF"
        );
        assertEq(c.ft.balanceOf(to), 0, "no FT refund to the recipient");
        assertEq(c.ft.balanceOf(address(meta)), meta.currency(id).zF, "the core holds exactly the book it claims");
        assertEq(c.ft.balanceOf(address(router)), 0, "and the swapper paid all of it");
    }

    /// @notice An exact-in exit clears its exercise whichever side of one F the vpAMM prices R.
    /// @dev Regression for Base Sepolia TTD (2026-10-23): the quadratic was solved on the
    /// position's real amounts while the swap priced on its virtual reserves, so below
    /// `rho = 1` the buy-back cost a few wei more than predicted and the exit reverted
    /// `Core__ExerciseShortfall`. Genesis opens at `rho = I_R`, so the premium sets the side. Before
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

    /// @notice The fiat-location P step: `contraction` writes `zF`, so it refuses to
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
        assertEq(bytes4(inner), Errors.Core__FLocationInvariantViolated.selector, "the fiat clause fired");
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

        uint256 kept = idleFloorOf(meta);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        assertEq(_idle(), kept, "every idle dollar above the buffer floor is deployed before the contraction");
        uint256 expected = _optR(id, exitF) / 1e12;
        expected -= Math.mulDiv(expected, meta.currency(id).gamma, 1e18, Math.Rounding.Ceil);
        assertGt(expected, kept, "not vacuous: the payout exceeds the idle USDC");
        uint256 venueBefore = aycValueOf(meta);
        uint256 markedBefore = meta.aycMarked(address(adapter));
        uint256 aUBefore = meta.aU();

        uint256 usdcOut = _contraction(id, holder, exitF, to);

        uint256 friction = aUBefore - meta.aU();
        assertEq(usdcOut, expected, "the exit pays what the quadratic priced");
        assertEq(IERC20(Addresses.USDC).balanceOf(to), usdcOut, "and it reached the recipient");
        assertEq(_idle(), 0, "the core withdrew the shortfall and no more");
        assertEq(
            venueBefore - aycValueOf(meta), usdcOut - kept + friction, "the venue fell by the shortfall plus friction"
        );
        assertEq(
            markedBefore - meta.aycMarked(address(adapter)), usdcOut - kept + friction, "the watermark followed it"
        );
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
    /// `L ~= sqrt(X_R*Y_F) ~ 4.08e18`, under the `L ~ 9.2e18` threshold: the sqrt-price step that
    /// exhausts `int128` on `amountCalculated` only reaches `sqrtPriceLimitX96` (a genuine short
    /// fill) below that line. Above it `SafeCastOverflow` fires first and `Core__IncompleteFill` is
    /// unreachable, as the standard fixture (`L ~ 4.1e23`) shows.
    uint256 internal constant PARTIAL_FILL_PROVISION = 1e6;

    function _createPartialFillCurrency() internal returns (bytes32) {
        _fillFloat(GENESIS_FLOAT);
        return _createCurrency("GHS", PARTIAL_FILL_PROVISION); // standard PREMIUM/BUFFER
    }

    /// @notice `Core__IncompleteFill`: the vpAMM refuses to fill a buy-back that asks for more
    /// redemption tokens than the pool holds.
    /// @dev Reached through the exact-out exit, which buys `usdcOut` whole dollars of R with no sizing
    /// solve in front of it: a payout of one dollar more than the pool's R can supply asks for `xR`
    /// plus under 1e12 wei, and the swap stops at the price limit. The exact-in exit reaches the guard
    /// only at sizes far above any circulating FT, so it is not driven here. Nothing is fabricated:
    /// the pool, the escrow and the call are the ordinary ones, on a currency provisioned at 1 USDC.
    function test_contraction_refusesAPartialFill() public {
        bytes32 id = _createPartialFillCurrency();
        (uint256 xR, uint256 yF) = _reserves(id);
        assertLt(
            Math.sqrt(xR * yF),
            9.2e18,
            "this pool's own L sits under the threshold that makes Core__IncompleteFill reachable"
        );
        uint256 usdcOut = xR / 1e12 + 1; // whole dollars of R, one dollar past what the pool holds
        assertLe(usdcOut, meta.currency(id).sU, "the escrow covers the payout, so the pool is what runs short");

        // The exit runs inside the VARQ pool's `beforeSwap`, so v4 wraps the core's revert.
        try router.contract_(id, int256(usdcOut), makeAddr("recipient")) returns (uint256) {
            revert("expected a partial fill, the swap filled completely");
        } catch (bytes memory wrapped) {
            bytes memory reason = _unwrapHookRevert(wrapped);
            bytes4 selector;
            uint256 filled;
            uint256 requested;
            assembly {
                selector := mload(add(reason, 0x20))
                filled := mload(add(reason, 0x24))
                requested := mload(add(reason, 0x44))
            }
            assertEq(selector, Errors.Core__IncompleteFill.selector, "the fill guard fired");
            assertEq(requested, usdcOut * 1e12, "for exactly the R the payout needs");
            assertLt(filled, requested, "and the pool delivered less");
        }
    }

    function test_contraction_oneVenue_gas() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        meta.deployIdle(address(adapter), deployableIdleOf(meta));
        uint256 paid = _contraction(id, holder, ftOut / 2, holder);
        vm.snapshotGasLastCall("contraction one venue");
        assertGt(paid, 0);
    }

    function test_contraction_twoVenues_gas() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        SusdsAdapter sky = new SusdsAdapter(address(meta), Addresses.USDC, Addresses.SUSDS, Addresses.PSM3, 2_000);
        _listAboveTheRamp(
            meta,
            address(sky),
            DataTypes.AdmissionParams(
                OPEN_CAP, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        meta.deployIdle(address(adapter), 1e6);
        meta.deployIdle(address(sky), deployableIdleOf(meta));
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
        _listAboveTheRamp(
            meta,
            address(sibling),
            DataTypes.AdmissionParams(
                OPEN_CAP, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        meta.deployIdle(address(adapter), 1_000e6);
        meta.deployIdle(address(sibling), deployableIdleOf(meta));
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
    /// holds value does not close it.
    function test_contraction_paysWhileAStaleVenueHoldsValue() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        uint256 ftOut = _expansion(id, EXPAND_IN, holder);
        FaultyAYCAdapter sibling = new FaultyAYCAdapter(address(meta), Addresses.USDC);
        _listAboveTheRamp(
            meta,
            address(sibling),
            DataTypes.AdmissionParams(
                OPEN_CAP, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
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
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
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
