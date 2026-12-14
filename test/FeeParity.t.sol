// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {RouteTest} from "./Route.t.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice What began as a SPIKE that measured where a venue fee's proceeds actually land now
/// records why the factory refuses to open one at all. The measurement did not change; what
/// changed is that it is no longer reachable live: `ViFiFactory.createCurrency` refuses a
/// nonzero `vpammFee` (`Factory__vpAMMFeeUnsupported`) before either pool opens, so the round trip this
/// file used to drive through a fee-bearing vpAMM can no longer be constructed. The two
/// fee-bearing tests below assert that refusal directly and keep the measured figures in their
/// docblocks as the reason the refusal exists. The vpAMM hook now ignores a pool fee, so the measured shortfall
/// describes the v4 pool the hook replaced and the refusal only keeps the key free of a fee.
/// @dev WHAT CANON SPECIFIES, so the divergence has something to be measured against. There is
/// ONE fee rate `gamma`, and `alpha + beta = 1` splits its proceeds between two CLAIMANTS
/// (`:107`): `Q_U` takes the `alpha` share as the vault LPs' income and sits inside `NAV_LP`
/// (`:89`, `:661`), while `B_U` takes the `beta` share as rent owed to wrapper-side LPs and is
/// a SEPARATE claimant — Proposition 9's `pi_U`, explicitly outside `NAV_LP`, and `:686` is
/// blunt that "`B_U` accrues only to `S_G`". So `alpha`/`beta` is a tunable dial between vault
/// and Guarantor.
/// @dev WHAT A VENUE FEE DOES INSTEAD. It is charged inside each swap, and its proceeds accrue
/// to whoever owns that pool's liquidity — the vpAMM position `MetaVifi` held (the vault), or
/// the ssAMM hook's reserves (`S_G`, the Guarantor). That is the same two claimants, so a venue
/// fee produces an `alpha`/`beta`-LIKE split as an emergent property. The question this spike
/// answered was whether that split was CONTROLLABLE — the vpAMM measurement below is the answer
/// for that leg, and it is "no" so sharply that the factory now refuses the configuration
/// outright rather than merely warning about it.
/// @dev THIS SPIKE WAS ONLY EVER POSSIBLE BECAUSE `_marks` READ FEE GROWTH. It previously
/// discarded both fee-growth returns of `getPositionInfo` and priced `liquidity` alone, so
/// every uncollected vpAMM fee was invisible to `navL()` — the vault would have been
/// under-marked by exactly the quantity the original measurement below found.
contract FeeParityTest is RouteTest {
    // 30 bps, Uniswap's middle tier and a valid v4 fee -- the size the shortfall below was
    // measured at.
    uint24 internal constant FEE_30BPS = 3000;

    function _roundTrip(bytes32 id, address who) internal returns (uint256 back, int256 navDelta) {
        uint256 nav0 = meta.navL();
        uint256 fiat = _usdcToFiat(id, who, ROUTE_IN, 0, who);
        back = _fiatToUsdc(id, who, fiat, 0, who);
        navDelta = int256(meta.navL()) - int256(nav0);
    }

    /// @notice The fee-free baseline both paths are measured against.
    function test_parity_baselineChargesNothing() public {
        bytes32 id = _createNgn();
        (uint256 back, int256 navDelta) = _roundTrip(id, makeAddr("user"));
        emit log_named_uint("BASELINE  user got back (6dp)", back);
        emit log_named_int("BASELINE  navL delta         ", navDelta);
        assertEq(ROUTE_IN - back, 1, "fee-free: the user loses one raw unit to rounding");
        // MEASURED, and my first guess of 0 was wrong: the user's rounding loss becomes the
        // vault's gain. Conservation, not leakage -- the unit the floored exit declines to pay
        // out stays in the marks, which is what navL can see.
        assertEq(navDelta, 1, "the vault keeps exactly the unit the user lost");
    }

    /// @notice OPTION 2, and the reason the factory now refuses it. Before
    /// `Factory__vpAMMFeeUnsupported` existed, this test opened a 30 bps fee-bearing vpAMM
    /// and drove the round trip through it: the entry survived it (an exact-input swap takes
    /// whatever the pool returns), but the exit did not -- `ExitMath.optimalR` solves canon's
    /// Definition 7 against a FEE-FREE constant product, so the fee-bearing swap cost more than
    /// the root predicted and the exercise leg came up short:
    /// `Core__ExerciseShortfall(available 666311282503255743027200, required
    /// 666411489669750130889467)`, a ~100.21 fiat-unit gap against the fee-free baseline's
    /// single-raw-unit rounding loss (`test_parity_baselineChargesNothing`). That measurement
    /// is the refusal's reason to exist: the factory refuses the configuration outright,
    /// before either pool opens, so the round trip this test used to drive is no longer
    /// reachable at all -- what it asserts now is that refusal, with the fee that was measured
    /// pinned in the payload.
    /// @dev Inlines `RouteTest._createNgnWith` rather than calling it, and funds/deploys the
    /// hook BEFORE arming `vm.expectRevert` -- calling the helper directly would arm the
    /// expectation against `_fillFloat`'s first external call (a fixture step that funds and
    /// approves), not against `createCurrency`.
    function test_parity_venueFeeBreaksTheExitQuadratic() public {
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        vm.expectRevert(abi.encodeWithSelector(Errors.Factory__vpAMMFeeUnsupported.selector, FEE_30BPS));
        _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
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
                varqHook: address(_deployVARQHookFor()),
                vpammFee: FEE_30BPS,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @notice The refusal is not sized to the shortfall it once measured. The 30 bps figure
    /// above was structural -- four orders of magnitude past the fee-free path's one raw unit,
    /// not fixed-point rounding -- but the factory's check does not scale with that magnitude:
    /// it refuses ANY nonzero `vpammFee`, including one far below the size ever shown to break
    /// the exit, rather than trying to draw a "safe" threshold under it.
    function test_parity_venueFeeShortfallIsStructuralNotRounding() public {
        uint24 tinyFee = 1; // 1/100th of a bp -- the smallest nonzero v4 fee, nowhere near 30 bps
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        vm.expectRevert(abi.encodeWithSelector(Errors.Factory__vpAMMFeeUnsupported.selector, tinyFee));
        _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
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
                varqHook: address(_deployVARQHookFor()),
                vpammFee: tinyFee,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }
}
