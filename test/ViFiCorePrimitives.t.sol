// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test, Vm} from "@forge-std/Test.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {CoreSlots} from "src/libraries/CoreSlots.sol";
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
        bytes32 vfeBase = CoreSlots.vfeBase(CCY);
        bytes32 vfeBefore = keccak256(abi.encode(core.extsload(vfeBase, 28)));

        vm.expectEmit(true, true, false, true);
        emit IViFiCore.Expansion(CCY, address(router), 0, 0);
        router.expansionPlan(usdc, CCY, 0, USER);

        assertFalse(core.isUnlocked(), "the plan closed");
        assertEq(core.deltaCount(), 0, "no delta remains");
        assertEq(router.recordedAmount0(), 0, "no USDC delta was booked");
        assertEq(router.recordedAmount1(), 0, "no vFiat delta was booked");
        assertEq(router.recordedPaid(), 0, "no settlement was credited");
        assertEq(router.recordedTouched(), 1, "the currency was still touched");
        assertEq(keccak256(abi.encode(core.extsload(vfeBase, 28))), vfeBefore, "the VFE did not move");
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
