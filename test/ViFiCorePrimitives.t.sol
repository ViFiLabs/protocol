// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test, Vm} from "@forge-std/Test.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {CoreStateDiff} from "test/utils/CoreStateDiff.sol";
import {Errors} from "src/utils/Errors.sol";
import {LockHarness, ClearingRouter} from "test/utils/LockHarness.sol";
import {MockToken} from "test/utils/TokenMocks.sol";

/// @notice The session-gated primitive door: the settlement behaviour the
/// spec-3 primitives own around their ledger libraries.
/// @dev The ledger math itself is measured in `ViFiCoreExpansion.t.sol` against
/// the library. This suite is about what the wrapper adds: the decimal
/// boundary, the delta pair, the touched-set registration, the log, and the
/// close-assert those choices have to survive.
contract ViFiCorePrimitivesTest is Test {
    bytes32 internal constant CCY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));
    address internal constant PROXY = address(0xA11CE);
    address internal constant USER = address(0xCA11);

    /// @dev The reference VFE, 18d, seeded at equilibrium so lambda is 1.
    uint256 internal constant SR = 100e18;
    uint256 internal constant YF = 1800e18;
    uint256 internal constant OR_EQ = 18e18;
    uint256 internal constant CU = 5e18;

    /// @dev USDC's native scale and the 18d up-scale the ledger applies.
    uint256 internal constant ONE_USDC = 1e6;
    uint256 internal constant USDC_SCALE = 1e12;

    LockHarness internal core;
    ClearingRouter internal router;
    MockToken internal usdc;

    function setUp() public {
        usdc = new MockToken("USD Coin", "USDC", 6);
        core = new LockHarness(address(usdc));
        router = new ClearingRouter(core);
        usdc.mint(address(router), 1_000_000e6);

        core.seedCurrency(CCY, PROXY);
        core.seedVfe(CCY, SR, YF, YF, OR_EQ, CU, 0, 0);
        vm.label(USER, "user");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     the expansion plan                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The whole point of the wrapper: a plan that expands, settles the
    /// USDC it owes, and takes the vFiat it is owed closes cleanly, which means
    /// both legs netted and every touched-currency invariant held at the close.
    function test_expansion_planSettlesUsdcAndTakesVFiat() public {
        uint256 amountIn = 100 * ONE_USDC;

        router.expansionPlan(usdc, CCY, amountIn, USER);

        assertEq(usdc.balanceOf(address(core)), amountIn, "the core escrowed the native input");
        assertGt(core.balanceOf(USER, uint256(CCY)), 0, "the user holds the minted claim");
        assertEq(
            core.balanceOf(USER, uint256(CCY)), uint256(uint128(router.recordedAmount1())), "claim equals the credit"
        );
    }

    /// @dev The returned position is the caller's, in the spec's binding:
    /// amount0 the external leg in native decimals, negative because the caller
    /// owes it; amount1 the vFiat leg at 18d, positive because it is owed.
    function test_expansion_returnsTheCallerPosition() public {
        uint256 amountIn = 100 * ONE_USDC;

        router.expansionPlan(usdc, CCY, amountIn, USER);

        assertEq(
            router.recordedAmount0(), -int128(uint128(amountIn)), "usdc leg is the native input, owed by the caller"
        );
        assertGt(router.recordedAmount1(), 0, "vFiat leg is owed to the caller");
    }

    /// @dev The input crosses the decimal boundary at the primitive, not at
    /// settlement: 100 USDC of native input has to move the 18d escrow by
    /// 100e18, or the ledger and the token balance disagree by 1e12.
    function test_expansion_upScalesTheNativeInputAtTheLedgerBoundary() public {
        uint256 amountIn = 100 * ONE_USDC;
        uint256 escrowBefore = core.euOf(CCY);

        router.expansionPlan(usdc, CCY, amountIn, USER);

        assertEq(core.euOf(CCY) - escrowBefore, amountIn * USDC_SCALE, "escrow grew by the up-scaled gross");
    }

    /// @dev The currency has to reach the touched set, or its I1-I5 and I9
    /// checks silently never run at the close.
    function test_expansion_registersTheCurrencyForTheCheckpoint() public {
        router.expansionPlan(usdc, CCY, 100 * ONE_USDC, USER);

        assertEq(router.recordedTouched(), 1, "the expanded currency is registered");
    }

    /// @dev Fires at the primitive, not at settlement (spec 4), with the gross
    /// native input and the 18d output.
    function test_expansion_emitsAtThePrimitive() public {
        uint256 amountIn = 100 * ONE_USDC;
        uint256 amountOut = 2700e18;

        vm.expectEmit(true, true, false, true);
        emit IViFiCore.Expansion(CCY, address(router), amountIn, amountOut);
        router.expansionPlan(usdc, CCY, amountIn, USER);
    }

    /// @dev Zero is the priced limit of a small expansion, so it remains an
    /// inert plan rather than paying a hot-path guard on every real call.
    function test_expansion_zeroInputIsAPricedNoOp() public {
        CoreStateDiff.Snapshot memory vfeBefore = CoreStateDiff.snapshot(vm, address(core), CCY);

        vm.expectEmit(true, true, false, true);
        emit IViFiCore.Expansion(CCY, address(router), 0, 0);
        router.expansionPlan(usdc, CCY, 0, USER);

        assertFalse(core.isUnlocked(), "the plan closed");
        assertEq(core.deltaCount(), 0, "no delta remains");
        assertEq(router.recordedAmount0(), 0, "no USDC delta was booked");
        assertEq(router.recordedAmount1(), 0, "no vFiat delta was booked");
        assertEq(router.recordedPaid(), 0, "no settlement was credited");
        assertEq(router.recordedTouched(), 1, "the currency was still touched");
        assertTrue(
            CoreStateDiff.identical(vfeBefore, CoreStateDiff.snapshot(vm, address(core), CCY)), "the VFE did not move"
        );
    }

    /// @dev The fee never forms a delta leg: it splits into the buckets, so the
    /// caller owes the gross and the escrow keeps the skim.
    function test_expansion_feeSplitsToTheBucketsWithoutADeltaLeg() public {
        core.seedVfe(CCY, SR, YF, YF, OR_EQ, CU, 30, 6000); // 0.30% fee, 60% alpha
        uint256 amountIn = 100 * ONE_USDC;

        router.expansionPlan(usdc, CCY, amountIn, USER);

        uint256 fee = (amountIn * USDC_SCALE * 30 + 9999) / 10_000;
        assertEq(core.quOf(CCY) + core.buOf(CCY), fee, "the whole skim landed in the buckets");
        assertEq(core.quOf(CCY), (fee * 6000) / 10_000, "alpha share to qU");
        assertEq(usdc.balanceOf(address(core)), amountIn, "the caller still owed the gross");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      the guards it owns                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Session-only: outside a lock there is no delta book to write into.
    function test_expansion_revertsOutsideASession() public {
        vm.expectRevert(Errors.VFC__CoreLocked.selector);
        core.expansion(CCY, 100 * ONE_USDC);
    }

    /// @dev An unregistered id has no VFE, so expanding it would mint against a
    /// ledger that does not exist.
    function test_expansion_revertsOnAnUnregisteredCurrency() public {
        bytes32 unknown = keccak256("UNREGISTERED.v1");

        vm.expectRevert(Errors.VFC__NotVFiat.selector);
        router.expansionPlan(usdc, unknown, 100 * ONE_USDC, USER);
    }

    /// @dev An unpriced currency cannot mint its fiat leg.
    function test_expansion_revertsWithoutAnOraclePrint() public {
        bytes32 unpriced = bytes32((uint256(1) << 160) | uint256(0xbeef));
        core.seedCurrency(unpriced, PROXY);

        vm.expectRevert(Errors.VARQ__NoRate.selector);
        router.expansionPlan(usdc, unpriced, 100 * ONE_USDC, USER);
    }

    /// @dev Leaving either leg open must die at the close rather than ship a
    /// half-settled session: the wrapper books deltas, it does not move value.
    function test_expansion_unsettledLegRevertsAtTheClose() public {
        vm.expectRevert(Errors.VFC__CurrencyNotSettled.selector);
        core.expandOnly(CCY, 100 * ONE_USDC);
    }
}

/// @notice The exit half of the primitive door, on its own fixture: the exit
/// draws from circulating fiat, so it seeds a holder where the entry seeds a
/// pool.
/// @dev The exit row itself is measured in `ViFiCoreContraction.t.sol` against
/// the library. This suite is about what the wrapper adds: the decimal
/// boundary, the delta pair, the touched-set registration, the log, and the
/// close-assert those choices have to survive.
contract ViFiCoreContractionPrimitiveTest is Test {
    bytes32 internal constant CCY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));
    address internal constant PROXY = address(0xA11CE);
    address internal constant USER = address(0xCA11);

    /// @dev CM's reference VFE, 18d: P_R = S_F/S_R = 18, pool at rho = 10.
    uint256 internal constant SR = 100e18;
    uint256 internal constant SF = 1800e18;
    uint256 internal constant YF = 1000e18;
    uint256 internal constant CU = 5e18;
    /// @dev The circulating fiat the exit draws from: S_F - Y_F.
    uint256 internal constant WF = 800e18;

    uint256 internal constant USDC_SCALE = 1e12;

    LockHarness internal core;
    ClearingRouter internal router;
    MockToken internal usdc;

    function setUp() public {
        usdc = new MockToken("USD Coin", "USDC", 6);
        core = new LockHarness(address(usdc));
        router = new ClearingRouter(core);
        usdc.mint(address(core), 1_000_000e6);

        core.seedCurrency(CCY, PROXY);
        core.seedVfe(CCY, SR, SF, YF, 0, CU, 0, 0);
        core.seedClaim(CCY, USER, WF);
        vm.prank(USER);
        core.approve(address(router), uint256(CCY), type(uint256).max);
        vm.label(USER, "user");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   the contraction plan                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The whole point of the wrapper: a plan that exits, burns the vFiat
    /// it owes and takes the USDC it is owed closes cleanly, which means both
    /// legs netted and every touched-currency invariant held at the close.
    function test_contraction_planBurnsVFiatAndTakesUsdc() public {
        uint256 exitF = 100e18;

        router.contractionPlan(usdc, CCY, exitF, USER, USER);

        assertEq(core.balanceOf(USER, uint256(CCY)), WF - exitF, "the claim was burned");
        assertGt(usdc.balanceOf(USER), 0, "the caller was paid natively");
        assertEq(usdc.balanceOf(USER), uint256(uint128(router.recordedAmount0())), "paid exactly the credit");
    }

    /// @dev The returned position is the caller's, in the spec's binding and
    /// the mirror of expansion: amount0 the external leg in native decimals,
    /// positive because it is owed to the caller; amount1 the vFiat leg at 18d,
    /// negative because the caller owes it.
    function test_contraction_returnsTheCallerPosition() public {
        uint256 exitF = 100e18;

        router.contractionPlan(usdc, CCY, exitF, USER, USER);

        assertGt(router.recordedAmount0(), 0, "usdc leg is owed to the caller");
        assertEq(router.recordedAmount1(), -int128(uint128(exitF)), "vFiat leg is the exit, owed by the caller");
    }

    /// @dev The payout crosses the decimal boundary at the primitive, not at
    /// settlement: what the caller is owed is the 18d row floored to 6d.
    function test_contraction_floorsThePayoutAtTheLedgerBoundary() public {
        uint256 exitF = 100e18;

        router.contractionPlan(usdc, CCY, exitF, USER, USER);

        uint256 nativeOut = uint256(uint128(router.recordedAmount0()));
        assertLt(nativeOut, SR / USDC_SCALE, "native, not the 18d figure");
        assertEq(usdc.balanceOf(USER), nativeOut, "the take paid the floored amount");
    }

    /// @dev The sub-scale residue the floor leaves would otherwise sit in
    /// escrow with no claimant, so it returns to the hub bucket and I1 stays
    /// whole. The close-assert is what proves it: a residue booked to neither
    /// side would fail I1 there.
    function test_contraction_sweepsTheSubScaleResidueToTheHub() public {
        uint256 exitF = 100e18 + 7; // a size whose payout cannot land on a 6d boundary

        router.contractionPlan(usdc, CCY, exitF, USER, USER);

        assertGt(core.huOf(CCY), 0, "the residue landed in the hub bucket");
    }

    /// @dev The currency has to reach the touched set, or its I1-I5 and I9
    /// checks silently never run at the close.
    function test_contraction_registersTheCurrencyForTheCheckpoint() public {
        router.contractionPlan(usdc, CCY, 100e18, USER, USER);

        assertEq(router.recordedTouched(), 1, "the exited currency is registered");
    }

    /// @dev Fires at the primitive, not at settlement (spec 4), with the 18d
    /// exit and the native payout.
    function test_contraction_emitsAtThePrimitive() public {
        uint256 exitF = 100e18;
        uint256 nativeOut = 3_525_418;

        vm.expectEmit(true, true, false, true);
        emit IViFiCore.Contraction(CCY, address(router), exitF, nativeOut);
        router.contractionPlan(usdc, CCY, exitF, USER, USER);
    }

    /// @dev The fee never forms a delta leg: it splits into the buckets, so the
    /// caller is owed the net and the escrow keeps the skim.
    function test_contraction_feeSplitsToTheBucketsWithoutADeltaLeg() public {
        core.seedVfe(CCY, SR, SF, YF, 0, CU, 30, 6000); // 0.30% fee, 60% alpha

        router.contractionPlan(usdc, CCY, 100e18, USER, USER);

        assertGt(core.quOf(CCY), 0, "alpha share to qU");
        assertGt(core.buOf(CCY), 0, "beta share to bU");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      the guards it owns                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Session-only: outside a lock there is no delta book to write into.
    function test_contraction_revertsOutsideASession() public {
        vm.expectRevert(Errors.VFC__CoreLocked.selector);
        core.contraction(CCY, 1e18);
    }

    /// @dev An unregistered id has no VFE, so exiting it would redeem against a
    /// ledger that does not exist.
    function test_contraction_revertsOnAnUnregisteredCurrency() public {
        vm.expectRevert(Errors.VFC__NotVFiat.selector);
        router.contractionPlan(usdc, keccak256("UNREGISTERED.v1"), 1e18, USER, USER);
    }

    /// @dev Leaving either leg open must die at the close rather than ship a
    /// half-settled session: the wrapper books deltas, it does not move value.
    function test_contraction_unsettledLegRevertsAtTheClose() public {
        vm.expectRevert(Errors.VFC__CurrencyNotSettled.selector);
        core.contractOnly(CCY, 100e18);
    }
}

/// @notice The swap half of the primitive door, on its own fixture: the trade
/// needs a listed book and circulating fiat where the entry needs neither.
/// @dev The curve itself is measured in `test/libraries/SSAMM.t.sol` and the
/// ledger row inside the library. This suite is about what the entrypoint adds:
/// the book gate, the delta pair, the modality move, the touched-set
/// registration, the log, and the close-assert those choices must survive.
contract ViFiCoreSwapPrimitiveTest is Test {
    bytes32 internal constant CCY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));
    address internal constant PROXY = address(0xA11CE);
    address internal constant USER = address(0xCA11);

    /// @dev A VFE backing the circulating fiat, and a balanced book at Curve's
    /// default amplification deep enough to price near par.
    uint256 internal constant SR = 100e18;
    uint256 internal constant YF = 1_000e18;
    uint256 internal constant CU = 5e18;
    uint256 internal constant HOLDINGS = 2_000_000e18;
    uint256 internal constant BOOK_LEG = 1_000_000e18;
    uint256 internal constant A_SS = 1000;

    LockHarness internal core;
    ClearingRouter internal router;
    MockToken internal rwa;
    bytes32 internal wrapper;

    function setUp() public {
        rwa = new MockToken("RWA Fiat", "RWA", 18);
        wrapper = bytes32(uint256(uint160(address(rwa))));

        core = new LockHarness(address(new MockToken("USD Coin", "USDC", 6)));
        router = new ClearingRouter(core);
        rwa.mint(address(core), BOOK_LEG);

        core.seedCurrency(CCY, PROXY);
        core.seedVfe(CCY, SR, YF, CU);
        core.seedHolder(CCY, USER, HOLDINGS);
        core.seedBook(CCY, wrapper, BOOK_LEG, BOOK_LEG, A_SS, 0);

        vm.prank(USER);
        core.approve(address(router), uint256(CCY), type(uint256).max);
        vm.label(USER, "user");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      the swap plan                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The whole point of the entrypoint: a plan that swaps, burns the
    /// vFiat it owes and takes the rwaFiat it is owed closes cleanly, which
    /// means both legs netted and every touched-currency invariant held.
    function test_swap_planBurnsVFiatAndTakesRwa() public {
        uint256 amountIn = 1_000e18;

        router.stableSwapPlan(rwa, CCY, amountIn, USER, USER);

        assertEq(core.balanceOf(USER, uint256(CCY)), HOLDINGS - amountIn, "the exact input left the wallet");
        assertGt(rwa.balanceOf(USER), 0, "the counter leg was paid out");
        assertEq(rwa.balanceOf(USER), uint256(uint128(router.recordedAmount0())), "paid exactly the credit");
    }

    /// @dev The returned position in the spec's binding: amount0 the external
    /// rwaFiat leg, positive because it is owed to the caller; amount1 the
    /// vFiat leg, negative because the caller owes it.
    function test_swap_returnsTheCallerPosition() public {
        uint256 amountIn = 1_000e18;

        router.stableSwapPlan(rwa, CCY, amountIn, USER, USER);

        assertGt(router.recordedAmount0(), 0, "rwa leg is owed to the caller");
        assertEq(router.recordedAmount1(), -int128(uint128(amountIn)), "vFiat leg is the input, owed by the caller");
    }

    /// @dev The row the ticket is named for. No supply, escrow or bucket term
    /// moves: both legs are user property, and the protocol takes nothing.
    function test_swap_leavesTheProtocolRowAllZero() public {
        uint256 sfBefore = core.sfOf(CCY);
        uint256 euBefore = core.euOf(CCY);
        uint256 quBefore = core.quOf(CCY);

        router.stableSwapPlan(rwa, CCY, 1_000e18, USER, USER);

        assertEq(core.sfOf(CCY), sfBefore, "fiat supply untouched");
        assertEq(core.euOf(CCY), euBefore, "escrow untouched");
        assertEq(core.quOf(CCY), quBefore, "buckets untouched");
    }

    /// @dev The modality move (CM 5.7): circulating fiat changes leaf, not
    /// total. The book's synthetic leg takes exactly what the tokenized leaf
    /// gives up, which is what I9 pairs at the close.
    function test_swap_movesFiatBetweenLeavesWithoutMovingTheTotal() public {
        uint256 amountIn = 1_000e18;
        uint256 wFBefore = core.wFOf(CCY);
        uint256 xSynBefore = core.xSynFOf(CCY);
        uint256 wTknBefore = core.wTknFOf(CCY);

        router.stableSwapPlan(rwa, CCY, amountIn, USER, USER);

        assertEq(core.wFOf(CCY), wFBefore, "the circulating total is still");
        assertEq(core.xSynFOf(CCY), xSynBefore + amountIn, "the book leaf took the input");
        assertEq(core.wTknFOf(CCY), wTknBefore - amountIn, "the tokenized leaf gave it up");
    }

    /// @dev The fee stays in the book as depth rather than accruing to the
    /// protocol, which is what raises the Guarantor share value.
    function test_swap_feeStaysInTheBook() public {
        uint256 amountIn = 1_000e18;
        core.seedBookFee(CCY, wrapper, 30); // 0.30%

        uint256 quBefore = core.quOf(CCY);
        router.stableSwapPlan(rwa, CCY, amountIn, USER, USER);

        uint256 paidOut = uint256(uint128(router.recordedAmount0()));
        assertEq(core.quOf(CCY), quBefore, "no protocol bucket saw the fee");
        assertGt(BOOK_LEG - paidOut, 0, "the book kept what the caller did not receive");
    }

    /// @dev The currency has to reach the touched set, or its checks silently
    /// never run at the close.
    function test_swap_registersTheCurrencyForTheCheckpoint() public {
        router.stableSwapPlan(rwa, CCY, 1_000e18, USER, USER);

        assertEq(router.recordedTouched(), 1, "the swapped currency is registered");
    }

    /// @dev Fires at the primitive, not at settlement (spec 4).
    function test_swap_emitsAtThePrimitive() public {
        vm.recordLogs();
        router.stableSwapPlan(rwa, CCY, 1_000e18, USER, USER);

        assertEq(uint256(uint128(router.recordedAmount0())), _loggedAmountOut(), "logged output is the credit");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     the guards it owns                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Session-only: outside a lock there is no delta book to write into.
    function test_swap_revertsOutsideASession() public {
        vm.expectRevert(Errors.VFC__CoreLocked.selector);
        core.swap(CCY, wrapper, true, 1e18);
    }

    /// @dev An unregistered id has no VFE, so its books cannot exist either.
    function test_swap_revertsOnAnUnregisteredCurrency() public {
        vm.expectRevert(Errors.VFC__NotVFiat.selector);
        core.swapOnly(keccak256("UNREGISTERED.v1"), wrapper, true, 1e18);
    }

    /// @dev An unlisted wrapper has no reserves, so there is no curve to price
    /// against; pricing an empty book would hand out the whole of nothing.
    function test_swap_revertsOnAnUnlistedWrapper() public {
        bytes32 unlisted = bytes32(uint256(uint160(address(0xDEAD))));

        vm.expectRevert(abi.encodeWithSelector(Errors.SSAMM__BookNotListed.selector, CCY, unlisted));
        core.swapOnly(CCY, unlisted, true, 1e18);
    }

    /// @dev `dy` hands the book a wei before the fee, so the smallest input
    /// prices to nothing while the input leg still settles into the book. That
    /// is a donation, not a trade, and it is the entry and exit rows'
    /// zero-output defect on the arm that floors the same way. The boundary's
    /// own arithmetic is pinned against the curve in `libraries/SSAMM.t.sol`.
    function test_swap_revertsWhenTheTradePricesToNothing() public {
        vm.expectRevert(Errors.SSAMM__ZeroOutput.selector);
        core.swapOnly(CCY, wrapper, true, 1);
    }

    /// @dev Leaving either leg open must die at the close rather than ship a
    /// half-settled session: the entrypoint books deltas, it does not move value.
    function test_swap_unsettledLegRevertsAtTheClose() public {
        vm.expectRevert(Errors.VFC__CurrencyNotSettled.selector);
        core.swapOnly(CCY, wrapper, true, 1_000e18);
    }

    /// @dev Reads the `Swap` log's `amountOut` word.
    function _loggedAmountOut() private returns (uint256 amountOut) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics[0] == IViFiCore.Swap.selector) {
                (,, amountOut) = abi.decode(logs[i].data, (bool, uint256, uint256));
                return amountOut;
            }
        }
        revert("no Swap log");
    }
}

/// @notice The Guarantor join, on its own fixture: a deposit needs a book that
/// already has a share price, which the swap suite's book does not.
/// @dev The share price itself is measured in `libraries/SSAMMJoin.t.sol`. This
/// suite is about what the entrypoint adds: the branch gate, the delta pair
/// with no take, the attribution, the debt carry, the touched-set registration,
/// the log, and the close-assert those choices must survive.
contract ViFiCoreJoinPrimitiveTest is Test {
    bytes32 internal constant CCY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));
    address internal constant PROXY = address(0xA11CE);
    address internal constant USER = address(0xCA11);
    address internal constant ISSUER = address(0x1550E4);
    address internal constant FRIEND = address(0xF41E4D);

    uint256 internal constant SR = 100e18;
    uint256 internal constant YF = 1_000e18;
    uint256 internal constant CU = 5e18;
    uint256 internal constant HOLDINGS = 2_000_000e18;
    uint256 internal constant BOOK_LEG = 1_000_000e18;
    uint256 internal constant A_SS = 1000;

    LockHarness internal core;
    ClearingRouter internal router;
    MockToken internal rwa;
    bytes32 internal wrapper;

    function setUp() public {
        rwa = new MockToken("RWA Fiat", "RWA", 18);
        wrapper = bytes32(uint256(uint160(address(rwa))));

        core = new LockHarness(address(new MockToken("USD Coin", "USDC", 6)));
        router = new ClearingRouter(core);
        rwa.mint(address(core), BOOK_LEG);

        core.seedCurrency(CCY, PROXY);
        core.seedVfe(CCY, SR, YF, CU);
        core.seedHolder(CCY, USER, HOLDINGS);
        core.seedBookConfig(CCY, wrapper, A_SS, 0);
        core.seedGenesis(CCY, wrapper, BOOK_LEG, BOOK_LEG, ISSUER);

        // The router pays the rwa leg in; the payer's vFiat burns from USER.
        rwa.mint(address(router), BOOK_LEG);
        vm.prank(USER);
        core.approve(address(router), uint256(CCY), type(uint256).max);

        vm.label(USER, "user");
        vm.label(ISSUER, "issuer");
        vm.label(FRIEND, "friend");
    }

    function _shares(uint256 n) internal view returns (uint256) {
        return core.totalSharesOf(CCY, wrapper) / n;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      the join's row                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The commitment mints and both reserves take their proportional leg.
    function test_join_mintsSharesAndTakesBothLegs() public {
        uint256 shares = _shares(10);
        (uint256 xPre, uint256 yPre) = core.bookLegsOf(CCY, wrapper);
        uint256 totalPre = core.totalSharesOf(CCY, wrapper);

        router.joinPlan(rwa, CCY, wrapper, int256(shares), USER, USER);

        (uint256 xPost, uint256 yPost) = core.bookLegsOf(CCY, wrapper);
        assertEq(core.sharesOf(CCY, wrapper, USER), shares, "the commitment minted");
        assertEq(core.totalSharesOf(CCY, wrapper), totalPre + shares, "and joined the total");
        assertEq(xPost - xPre, (xPre * shares + totalPre - 1) / totalPre, "the synthetic leg landed");
        assertEq(yPost - yPre, (yPre * shares + totalPre - 1) / totalPre, "and so did the rwa leg");
    }

    /// @dev A deposit is owed by the caller on BOTH legs, so both deltas are
    /// negative and no take exists - the shares are book entries, not a payout.
    function test_join_owesBothLegsAndTakesNothing() public {
        router.joinPlan(rwa, CCY, wrapper, int256(_shares(10)), USER, USER);

        assertLt(router.recordedAmount0(), 0, "the rwa leg is owed by the caller");
        assertLt(router.recordedAmount1(), 0, "and so is the vFiat leg");
    }

    /// @dev The synthetic leg is a location inside W_F, so the deposit relocates
    /// circulating fiat rather than issuing it. The settling burn removes what
    /// the row credited, which is why the aggregate must come out unmoved.
    function test_join_movesFiatBetweenLeavesWithoutMovingTheTotal() public {
        uint256 sfPre = core.sfOf(CCY);

        router.joinPlan(rwa, CCY, wrapper, int256(_shares(10)), USER, USER);

        assertEq(core.sfOf(CCY), sfPre, "supply moved");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  attribution and rent                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Crediting a third party is a gift, never a transfer: the shares are
    /// non-transferable, so `who` can only gain a position, and the payer's own
    /// holding is untouched. That is why the credit needs no authorization.
    function test_join_creditsAThirdPartyWithoutTouchingThePayer() public {
        uint256 shares = _shares(10);

        router.joinPlan(rwa, CCY, wrapper, int256(shares), FRIEND, USER);

        assertEq(core.sharesOf(CCY, wrapper, FRIEND), shares, "the friend was credited");
        assertEq(core.sharesOf(CCY, wrapper, USER), 0, "the payer holds nothing");
        assertEq(core.sharesOf(CCY, wrapper, ISSUER), core.totalSharesOf(CCY, wrapper) - shares, "issuer untouched");
    }

    /// @dev An entrant joining a book that has already accrued rent earns none
    /// of it: the debt carries up by the accumulator on exactly the new shares,
    /// so `claimable = g*aB - d` opens at zero.
    function test_join_entrantEarnsNoRentForPeriodsBeforeJoining() public {
        uint256 aB = 7e18;
        core.seedRentAccumulator(CCY, wrapper, aB);
        uint256 shares = _shares(10);

        router.joinPlan(rwa, CCY, wrapper, int256(shares), USER, USER);

        assertEq(core.rentDebtOf(CCY, wrapper, USER), shares * aB, "the entrant opened with a claim");
    }

    /// @dev And a top-up forfeits nothing: the standing claim is the same
    /// before and after, because the debt rose only by the new shares' worth.
    function test_join_topUpNeitherEarnsNorForfeits() public {
        uint256 aB = 7e18;
        uint256 first = _shares(10);
        router.joinPlan(rwa, CCY, wrapper, int256(first), USER, USER);

        // Rent accrues against the position, then the holder adds to it.
        core.seedRentAccumulator(CCY, wrapper, aB);
        uint256 claimBefore = core.sharesOf(CCY, wrapper, USER) * aB - core.rentDebtOf(CCY, wrapper, USER);

        router.joinPlan(rwa, CCY, wrapper, int256(_shares(20)), USER, USER);

        uint256 claimAfter = core.sharesOf(CCY, wrapper, USER) * aB - core.rentDebtOf(CCY, wrapper, USER);
        assertEq(claimAfter, claimBefore, "the top-up moved the standing claim");
        assertGt(claimBefore, 0, "and the claim was non-trivial");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        the guards                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The share price is reserves over shares. A listed book with none
    /// has no price, and the first depositor would set it unilaterally - the
    /// donation-inflation surface. Genesis seeds the book so that depositor
    /// never exists (spec 7.1.1); this asserts the seeding is load-bearing.
    function test_join_revertsOnABookGenesisNeverSeeded() public {
        MockToken other = new MockToken("Other RWA", "ORWA", 18);
        bytes32 unseeded = bytes32(uint256(uint160(address(other))));
        core.seedBook(CCY, unseeded, BOOK_LEG, BOOK_LEG, A_SS, 0);

        vm.expectRevert(abi.encodeWithSelector(Errors.SSAMM__BookNotSeeded.selector, CCY, unseeded));
        core.joinOnly(CCY, unseeded, int256(1e18), USER);
    }

    /// @dev The classic inflation attack needs the attacker to be first in, set
    /// the price by donation, and round the next depositor to zero. Being first
    /// is the step the seeding removes, so the attack cannot start.
    function test_join_donationCannotInflateTheSharePrice() public {
        // The attacker donates a reserve leg outright, the usual price pump.
        rwa.mint(address(core), BOOK_LEG);
        uint256 shares = _shares(10);

        router.joinPlan(rwa, CCY, wrapper, int256(shares), USER, USER);

        // The price read internal balances, not `balanceOf`, so the donation
        // never entered it and the honest depositor got their full share.
        assertEq(core.sharesOf(CCY, wrapper, USER), shares, "the donation moved the price");
    }

    function test_join_revertsOnZeroShares() public {
        vm.expectRevert(Errors.SSAMM__ZeroShares.selector);
        core.joinOnly(CCY, wrapper, 0, USER);
    }

    /// @dev The matured release is #44. Until it lands the sign is rejected
    /// rather than silently treated as a deposit.
    function test_join_revertsOnTheReleaseBranch() public {
        vm.expectRevert(Errors.SSAMM__NotImplemented.selector);
        core.joinOnly(CCY, wrapper, -int256(1e18), USER);
    }

    function test_join_revertsOnAnUnlistedWrapper() public {
        bytes32 unlisted = bytes32(uint256(uint160(address(0xDEAD))));

        vm.expectRevert(abi.encodeWithSelector(Errors.SSAMM__BookNotListed.selector, CCY, unlisted));
        core.joinOnly(CCY, unlisted, int256(1e18), USER);
    }

    function test_join_revertsOnAnUnregisteredCurrency() public {
        vm.expectRevert(Errors.VFC__NotVFiat.selector);
        core.joinOnly(keccak256("UNREGISTERED.v1"), wrapper, int256(1e18), USER);
    }

    function test_join_revertsOutsideASession() public {
        vm.expectRevert(Errors.VFC__CoreLocked.selector);
        core.modifyLiquidity(CCY, wrapper, int256(1e18), USER);
    }

    /// @dev Leaving either leg open must die at the close rather than ship a
    /// half-settled session: the entrypoint books deltas, it does not move
    /// value. A deposit owes both legs, so neither can be skipped.
    function test_join_unsettledLegRevertsAtTheClose() public {
        // Read the price before arming: `expectRevert` binds the next call, and
        // a view in the argument list would take it instead of the join.
        uint256 shares = _shares(10);

        vm.expectRevert(Errors.VFC__CurrencyNotSettled.selector);
        core.joinOnly(CCY, wrapper, int256(shares), USER);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    genesis seeding                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The opening commitment is the book's invariant, which at a balanced
    /// book is the sum of the legs. That is the price every later join is
    /// quoted against, so it is worth pinning rather than inferring.
    function test_seed_opensAtTheBooksInvariant() public view {
        assertEq(core.totalSharesOf(CCY, wrapper), BOOK_LEG * 2, "the opening shares are D");
        assertEq(core.sharesOf(CCY, wrapper, ISSUER), BOOK_LEG * 2, "and they are the Issuer's");
    }

    /// @dev Genesis is the one caller that may set a price, and only once: a
    /// second seeding would reprice the book under the Guarantors already in it.
    function test_seed_revertsOnAlreadySeededBook() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.SSAMM__BookAlreadySeeded.selector, CCY, wrapper));
        core.seedGenesis(CCY, wrapper, BOOK_LEG, BOOK_LEG, ISSUER);
    }

    /// @dev A one-legged opening has no ratio to hold the peg against.
    function test_seed_revertsOnAnEmptyLeg() public {
        MockToken other = new MockToken("Other RWA", "ORWA", 18);
        bytes32 fresh = bytes32(uint256(uint160(address(other))));
        core.seedBookConfig(CCY, fresh, A_SS, 0);

        vm.expectRevert(Errors.SSAMM__ZeroShares.selector);
        core.seedGenesis(CCY, fresh, BOOK_LEG, 0, ISSUER);
    }

    /// @dev The genesis deposit books no `wF` of its own: the vFiat is minted
    /// into the position rather than pulled from a holder, so the mint carries
    /// that credit and the deposit only moves the modality aggregate. Getting
    /// this wrong double-counts circulating supply and breaks I9 at the close.
    function test_seed_leavesTheCirculatingTotalToTheMint() public {
        MockToken other = new MockToken("Other RWA", "ORWA", 18);
        bytes32 fresh = bytes32(uint256(uint160(address(other))));
        core.seedBookConfig(CCY, fresh, A_SS, 0);
        uint256 wfPre = core.wFOf(CCY);
        uint256 xSynPre = core.xSynFOf(CCY);

        core.seedGenesis(CCY, fresh, 1_000e18, 1_000e18, ISSUER);

        // The harness stands in for the mint, so wF rises by exactly the mint.
        assertEq(core.wFOf(CCY), wfPre + 1_000e18, "the deposit added a second credit");
        assertEq(core.xSynFOf(CCY), xSynPre + 1_000e18, "the modality aggregate missed it");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     no dilution                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A join never dilutes the Guarantors already in the book. Each pays
    /// its proportional legs, so the reserves behind one share can only hold or
    /// rise - the ceiling on both legs is what makes it rise rather than drift
    /// down a wei at a time.
    function test_fuzz_join_neverDilutesStandingGuarantors(uint256 a, uint256 b, uint256 c) public {
        uint256 total = core.totalSharesOf(CCY, wrapper);
        // Bounded by what the payer holds and the router can pay in: three
        // joins at the book's full size would exhaust both, and the property
        // under test is about the price, not about running the fixture dry.
        uint256 cap = total / 100;
        uint256[3] memory asks = [bound(a, 1e12, cap), bound(b, 1e12, cap), bound(c, 1e12, cap)];

        for (uint256 i = 0; i < asks.length; i++) {
            (uint256 xPre, uint256 yPre) = core.bookLegsOf(CCY, wrapper);
            uint256 sharesPre = core.totalSharesOf(CCY, wrapper);

            router.joinPlan(rwa, CCY, wrapper, int256(asks[i]), USER, USER);

            (uint256 xPost, uint256 yPost) = core.bookLegsOf(CCY, wrapper);
            uint256 sharesPost = core.totalSharesOf(CCY, wrapper);

            // reserve-per-share, cross-multiplied so neither side rounds.
            assertGe(xPost * sharesPre, xPre * sharesPost, "the synthetic leg diluted");
            assertGe(yPost * sharesPre, yPre * sharesPost, "the rwa leg diluted");
        }
    }
}
