// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {RouteTest} from "./Route.t.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {Addresses} from "src/Addresses.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @notice A SPIKE, not a specification. Measures where a venue fee's proceeds actually land
/// against where canon's `gamma` fee would send them, so the two paths can be compared on
/// evidence rather than on argument. Nothing here asserts a target: the assertions pin what was
/// measured, and the report reads the logs.
/// @dev WHAT CANON SPECIFIES, so the divergence has something to be measured against. There is
/// ONE fee rate `gamma`, and `alpha + beta = 1` splits its proceeds between two CLAIMANTS
/// (`:107`): `Q_U` takes the `alpha` share as the vault LPs' income and sits inside `NAV_LP`
/// (`:89`, `:660`), while `B_U` takes the `beta` share as rent owed to wrapper-side LPs and is
/// a SEPARATE claimant — Proposition 9's `pi_U`, explicitly outside `NAV_LP`, and `:686` is
/// blunt that "`B_U` accrues only to `S_G`". So `alpha`/`beta` is a tunable dial between vault
/// and Guarantor.
/// @dev WHAT A VENUE FEE DOES INSTEAD. It is charged inside each swap, and its proceeds accrue
/// to whoever owns that pool's liquidity — the vpAMM position `MetaVifi` holds (the vault), or
/// the ssAMM hook's reserves (`S_G`, the Guarantor). That is the same two claimants, so a venue
/// fee produces an `alpha`/`beta`-LIKE split as an emergent property. The question this spike
/// answers is whether that split is CONTROLLABLE, and the answer is what the numbers below say.
/// @dev THIS SPIKE IS ONLY POSSIBLE BECAUSE `_marks` NOW READS FEE GROWTH. It previously
/// discarded both fee-growth returns of `getPositionInfo` and priced `liquidity` alone, so
/// every uncollected vpAMM fee was invisible to `navL()` — the vault would have been
/// under-marked by exactly the quantity being measured here.
contract FeeParityTest is RouteTest {
    // 30 bps, Uniswap's middle tier and a valid v4 fee.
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
        // out stays in the marks, which is what M3 made navL able to see.
        assertEq(navDelta, 1, "the vault keeps exactly the unit the user lost");
    }

    /// @notice OPTION 2, measured: a 30 bps vpAMM fee on the same round trip.
    /// @dev The route crosses the vpAMM TWICE — `expansion` swaps R forward, `contraction` buys
    /// it back — so a round trip pays this fee on both legs, where canon's `gamma` would be
    /// charged once per operation on the USDC leg.
    function test_parity_venueFeeBreaksTheExitQuadratic() public {
        vpammFeeOverride = FEE_30BPS;
        bytes32 id = _createNgn();
        address user = makeAddr("user");

        // The entry survives a fee-bearing pool: it is an exact-input swap and takes whatever
        // the pool returns.
        uint256 fiat = _usdcToFiat(id, user, ROUTE_IN, 0, user);
        assertGt(fiat, 0, "entry still prices through a fee-bearing vpAMM");

        // The exit does not. `ExitMath.optimalR` solves canon's Definition 7 against a
        // FEE-FREE constant product, so the fee-bearing swap costs more than the root
        // predicted and the exercise leg comes up short.
        // Driven through the router DIRECTLY rather than through `_fiatToUsdc`, because that
        // helper funds and approves first and `vm.expectRevert` binds to the FIRST call it sees
        // -- it would have armed against `deal`, not against the exit. Fund and approve, then
        // arm, then call.
        fundCNGN(user, fiat);
        vm.startPrank(user);
        IERC20(Addresses.CNGN).approve(address(router), fiat);
        // Full payload, not just the selector: this pins the SIZE of the breakage. Available
        // 666,311.28 against 666,411.49 required -- short by 100.21 fiat units, four orders of
        // magnitude past the single raw unit the fee-free path costs. Structural, not rounding.
        vm.expectRevert(
            abi.encodeWithSelector(
                MetaVifi.ExerciseShortfall.selector, 666311282503255743027200, 666411489669750130889467
            )
        );
        router.fiatToUsdc(id, fiat, 0, user);
        vm.stopPrank();
    }

    /// @notice The size of the breakage, so the report quotes a measured gap rather than "it
    /// reverts". Entry-only, since the exit cannot complete at all.
    function test_parity_venueFeeShortfallIsStructuralNotRounding() public {
        vpammFeeOverride = FEE_30BPS;
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        uint256 fiat = _usdcToFiat(id, user, ROUTE_IN, 0, user);

        uint256 navBefore = meta.navL();
        emit log_named_uint("entry fiat out (18dp)", fiat);
        emit log_named_int("navL delta on entry alone", int256(meta.navL()) - int256(navBefore));
        // The revert payload carries both sides; the shortfall is ~100 fiat units on ~666,411,
        // four orders of magnitude past the one-unit rounding the fee-free path costs.
        try this.exitOnce(id, user, fiat) {
            emit log_string("exit unexpectedly succeeded");
        } catch (bytes memory err) {
            emit log_named_bytes("exit reverted with", err);
        }
    }

    function exitOnce(bytes32 id, address user, uint256 fiat) external returns (uint256) {
        return _fiatToUsdc(id, user, fiat, 0, user);
    }
}
