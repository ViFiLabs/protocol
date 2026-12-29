// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {HolderCutFixture} from "test/utils/HolderCutFixture.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {USDC_TO_WAD} from "src/MetaVifi.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice claimFiat and claimRent refuse while a venue that holds value does not answer, as the vault refuses to
/// price: a loss on a silent venue reads at its watermark, so a claim paid inside the silence would put the later cut on
/// the claims still waiting. Real core, real Morpho venue on a Base fork; the silence is a mocked revert on the
/// venue's valuation read and the loss moves venue shares out of the adapter
contract TerminationLibFrozenVenueTest is HolderCutFixture {
    bytes4 internal constant FROZEN = bytes4(keccak256("Core__ClaimWaitsForFrozenVenue(uint256)"));
    uint256 internal constant FREEZE_WINDOW = 7 days;
    uint256 internal constant WRITE_DOWN_OPENS = FREEZE_WINDOW - 1 days;
    uint256 internal constant CUT = 5_000e6;
    // The most the fuzzed loss reaches into the holders' claims, USDC 6 dp.
    uint256 internal constant MAX_REACH = 5_000e6;
    // A later venue's exposure cap must sit under the launch ramp's initial bound.
    uint256 internal constant EMPTY_VENUE_CAP = 1_000e6;
    uint256 internal constant SECOND_VENUE_DEPOSIT = 100e6;
    bytes32 internal constant EVIDENCE = bytes32("evidence");

    /*  fixture  */

    function _silence(address venue) internal {
        vm.mockCallRevert(venue, abi.encodeWithSelector(BaseAYCAdapter.valuationInUSDC.selector), "");
    }

    function _terminate() internal {
        _stage(EXPAND, EXPAND_SECOND, false);
        meta.cosignTermination(id);
        keeper.declareTermination(id);
        assertTrue(meta.currency(id).terminated, "the currency is closed");
    }

    /// @dev A silent venue with no mark yet to stamp it: the vault already refuses to price
    function _silentUnstamped(uint256 loss) internal returns (uint256 trueValue) {
        _venueLoss(loss);
        trueValue = adapter.valuationInUSDC();
        assertLt(trueValue, meta.aycMarked(address(adapter)), "the venue is worth less than its watermark");
        _silence(address(adapter));
        assertEq(meta.silentSince(address(adapter)), 0, "no mark has stamped the silence");
    }

    /// @dev A second, empty and readable venue over the same Morpho vault
    function _listSecondVenue() internal returns (ERC4626Adapter second) {
        second = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(
            address(second),
            DataTypes.AdmissionParams(
                EMPTY_VENUE_CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
    }

    function _stamp() internal returns (uint256 silentAt) {
        keeper.markYield();
        silentAt = meta.silentSince(address(adapter));
        assertGt(silentAt, 0, "the mark stamped the silence");
    }

    function _frozenHeld() internal view returns (uint256 held) {
        (,, held) = meta.aycStatus();
        assertGt(held, 0, "the vault's own freeze guard sees the silence");
    }

    /// @dev who claims all its vFiat and the door refuses with the frozen-venue error, naming the vault's frozen sum
    function _fiatRefused(address who) internal {
        (, uint256 fiat) = _claimOf(who);
        _fiatRefused(who, fiat);
    }

    function _fiatRefused(address who, uint256 fiat) internal {
        uint256 held = _frozenHeld();
        vm.expectRevert(abi.encodeWithSelector(FROZEN, held));
        vm.prank(who);
        meta.claimFiat(id, fiat);
    }

    function _rentRefused() internal {
        uint256 held = _frozenHeld();
        vm.expectRevert(abi.encodeWithSelector(FROZEN, held));
        meta.claimRent(id, issuer);
    }

    /*  claimFiat  */

    /// @dev A terminated currency, a venue loss and silence that no mark has stamped: the claim is refused, and it
    /// stays refused until the freeze window of the stamped silence ends, when it pays on the watermark as the vault
    /// prices again
    function test_claimFiat_revertsWhileFrozenWithNoMarkYetAndPaysAfterTheWindow() public {
        _terminate();
        _silentUnstamped(_lossIntoTheClaims(CUT));
        _fiatRefused(user2);
        _fiatRefused(user);

        uint256 silentAt = _stamp();
        _fiatRefused(user2);
        vm.warp(silentAt + FREEZE_WINDOW - 1);
        _fiatRefused(user2);

        vm.warp(silentAt + FREEZE_WINDOW);
        (,, uint256 held) = meta.aycStatus();
        assertEq(held, 0, "the window is over");
        (uint256 claim, uint256 paid) = _claimFiat(user2);
        assertEq(paid, claim, "paid on the watermark");
    }

    /// @dev The same with the silence stamped by a mark before the first claim
    function test_claimFiat_revertsWhileFrozenWithAStampedSilenceAndPaysAfterTheWindow() public {
        _terminate();
        _silentUnstamped(_lossIntoTheClaims(CUT));
        uint256 silentAt = _stamp();
        _fiatRefused(user2);
        _fiatRefused(user);

        vm.warp(silentAt + FREEZE_WINDOW);
        (uint256 claim, uint256 paid) = _claimFiat(user);
        assertEq(paid, claim, "paid on the watermark");
    }

    /// @dev A refused claim burns nothing and moves nothing
    function test_claimFiat_aRefusedClaimChangesNothing() public {
        _terminate();
        _silentUnstamped(_lossIntoTheClaims(CUT));
        DataTypes.Currency memory before_ = meta.currency(id);
        uint256 balanceBefore = before_.ft.balanceOf(user2);
        uint256 idleBefore = usdc.balanceOf(address(meta));
        _fiatRefused(user2);
        DataTypes.Currency memory after_ = meta.currency(id);
        assertEq(after_.sU, before_.sU, "the escrow is untouched");
        assertEq(after_.sLossU, before_.sLossU, "so is the cut");
        assertEq(after_.ft.balanceOf(user2), balanceBefore, "the FT is not burned");
        assertEq(usdc.balanceOf(address(meta)), idleBefore, "no USDC left the core");
    }

    /// @dev With a second readable venue and an open redeemer reservation, the refusal names the frozen venue's mark,
    /// not the venues' total
    function test_claimFiat_theErrorNamesTheFrozenSumAndNotTheTotalWithAnOpenReservation() public {
        _terminate();
        ERC4626Adapter second = _listSecondVenue();
        meta.deployIdle(address(second), SECOND_VENUE_DEPOSIT);
        assertGt(meta.aycMarked(address(second)), 0, "the second venue holds value");
        assertGt(meta.aResU(), 0, "a redeemer reservation is open");
        _silentUnstamped(_lossIntoTheClaims(CUT));

        (uint256 total,, uint256 held) = meta.aycStatus();
        assertEq(held, meta.aycMarked(address(adapter)), "the frozen sum is the silent venue's mark");
        assertGt(total, held, "the total counts the readable venue too");
        _fiatRefused(user2);
        _stamp();
        _rentRefused();
    }

    /// @dev A frozen sum of one raw unit still refuses: a write-down inside the window leaves the venue at 1
    function test_claimFiat_aFrozenSumOfOneUnitStillRefuses() public {
        _terminate();
        uint256 trueValue = _silentUnstamped(_lossIntoTheClaims(CUT));
        uint256 silentAt = _stamp();
        vm.warp(silentAt + WRITE_DOWN_OPENS);
        assertGt(trueValue, 1, "the write-down is below the watermark");
        keeper.writeDown(address(adapter), 1, EVIDENCE);
        assertEq(_frozenHeld(), 1, "the venue is held at one unit");
        _fiatRefused(user2);

        vm.warp(silentAt + FREEZE_WINDOW);
        vm.clearMockedCalls();
        _claimFiat(user2);
    }

    /*  claimRent  */

    /// @dev A live currency: the rent claim reaches the same venue read, so it is refused while the venue is frozen
    /// and pays the whole rent on the watermark after the window
    function test_claimRent_revertsWhileFrozenOnALiveCurrencyAndPaysAfterTheWindow() public {
        _stage(EXPAND, 0, false);
        assertGt(meta.currency(id).bU, 0, "the Guarantors have rent");
        _silentUnstamped(_lossIntoTheClaims(HOLDERS_LOSS));
        assertFalse(meta.currency(id).terminated, "the currency is live");
        _rentRefused();

        uint256 silentAt = _stamp();
        _rentRefused();
        vm.warp(silentAt + FREEZE_WINDOW - 1);
        _rentRefused();

        vm.warp(silentAt + FREEZE_WINDOW);
        (uint256 owed, uint256 paid) = _claimRent();
        assertGt(paid, 0, "the rent pays");
        assertEq(paid, owed, "in full, on the watermark");
    }

    /*  controls  */

    /// @dev An empty venue that stops answering holds nothing a loss could hide in: neither claim waits for it
    function test_claims_anEmptyUnreadableVenueDoesNotBlock() public {
        _terminate();
        ERC4626Adapter empty = _listSecondVenue();
        assertEq(empty.principal(), 0, "the venue holds nothing");
        _silence(address(empty));
        (, address[] memory unreadable, uint256 held) = meta.aycStatus();
        assertEq(held, 0, "the vault sees no frozen value");
        assertEq(unreadable.length, 0, "an empty venue reads as a trusted zero");

        (uint256 claim, uint256 paid) = _claimFiat(user);
        assertEq(paid, claim, "the holder is paid");
        (uint256 owed, uint256 rent) = _claimRent();
        assertGt(owed, 0, "the Guarantor has rent");
        assertEq(rent, owed, "and is paid");
    }

    /// @dev A readable venue behaves as before: a loss it shows is refused by the loss gate, not the freeze gate, and
    /// the claims pay once the mark has booked it
    function test_claimFiat_aReadableVenueKeepsTheLossGate() public {
        _terminate();
        _venueLoss(_lossIntoTheClaims(CUT));
        (,, uint256 held) = meta.aycStatus();
        assertEq(held, 0, "nothing is frozen");
        (, uint256 fiat) = _claimOf(user2);
        vm.expectPartialRevert(Errors.Core__ForcedRealizationRequired.selector);
        vm.prank(user2);
        meta.claimFiat(id, fiat);

        _markTwice();
        (uint256 claim, uint256 paid) = _claimFiat(user2);
        assertLe(paid, claim, "paid at most the claim, after the cut");
    }

    /// @dev A venue that answers is not frozen, so a claim with no loss pays at once
    function test_claims_aReadableVenueWithNoLossPays() public {
        _terminate();
        (uint256 claim, uint256 paid) = _claimFiat(user);
        assertEq(paid, claim, "paid in full");
        (uint256 owed, uint256 rent) = _claimRent();
        assertEq(rent, owed, "the rent pays");
    }

    /*  ordering  */

    /// @dev A holder who waits out the freeze is cut the same whether it claims before or after the other holder. The
    /// claims made inside the freeze are refused, so nobody is paid ahead of the write-down. The waiting holder's pay
    /// is the pay of a venue that stayed readable
    function test_claimFiat_theWaitingHoldersCutDoesNotDependOnTheClaimOrder() public {
        _terminate();
        uint256 loss = _lossIntoTheClaims(CUT);

        uint256 fairUser;
        uint256 fairUser2;
        {
            uint256 snap = vm.snapshotState();
            _venueLoss(loss);
            _markTwice();
            (, fairUser) = _claimFiat(user);
            (, fairUser2) = _claimFiat(user2);
            vm.revertToState(snap);
        }

        uint256 trueValue = _silentUnstamped(loss);
        uint256 silentAt = _stamp();
        _fiatRefused(user2);
        vm.warp(silentAt + WRITE_DOWN_OPENS);
        keeper.writeDown(address(adapter), trueValue, EVIDENCE);
        assertGt(meta.currency(id).sLossU, 0, "the write-down cut the holders' claims");
        _fiatRefused(user2);
        vm.warp(silentAt + FREEZE_WINDOW);
        vm.clearMockedCalls();

        uint256 snap2 = vm.snapshotState();
        (, uint256 userFirst) = _claimFiat(user);
        (, uint256 user2Second) = _claimFiat(user2);
        vm.revertToState(snap2);
        (, uint256 user2First) = _claimFiat(user2);
        (, uint256 userSecond) = _claimFiat(user);

        emit log_named_uint("user paid first", userFirst);
        emit log_named_uint("user paid second", userSecond);
        emit log_named_uint("user2 paid first", user2First);
        emit log_named_uint("user2 paid second", user2Second);
        emit log_named_uint("user paid, readable venue", fairUser);
        emit log_named_uint("user2 paid, readable venue", fairUser2);
        assertApproxEqAbs(userFirst, userSecond, CUT_ROUNDING, "the waiting holder's pay does not depend on the order");
        assertApproxEqAbs(user2First, user2Second, CUT_ROUNDING, "nor does the other holder's");
        assertApproxEqAbs(userFirst, fairUser, CUT_ROUNDING, "and it is the pay of a venue that stayed readable");
        assertApproxEqAbs(user2First, fairUser2, CUT_ROUNDING, "for both holders");
    }

    /*  fuzz  */

    /// @dev Over the size of the claim and of the loss: while the venue is frozen the claim is refused with the exact
    /// error, and once the window ends it pays at most the claim
    /// @dev Run count capped per profile: each run stages a vault, a currency and a venue on the fork and plays the
    /// loss twice.
    /// forge-config: default.fuzz.runs = 20
    /// forge-config: pr.fuzz.runs = 40
    /// forge-config: ci.fuzz.runs = 80
    /// forge-config: nightly.fuzz.runs = 200
    function test_fuzz_claimFiat_refusesWhileFrozenAndPaysAfterTheWindow(uint256 fiatSeed, uint256 reachSeed) public {
        _terminate();
        uint256 loss = _lossIntoTheClaims(0) + bound(reachSeed, 0, MAX_REACH);
        _silentUnstamped(loss);
        (, uint256 fiatMax) = _claimOf(user2);
        uint256 fiat = bound(fiatSeed, 1, fiatMax);

        _fiatRefused(user2, fiat);
        uint256 silentAt = _stamp();
        vm.warp(silentAt + FREEZE_WINDOW - 1);
        _fiatRefused(user2, fiat);

        vm.warp(silentAt + FREEZE_WINDOW);
        DataTypes.Currency memory c = meta.currency(id);
        uint256 claim = Math.mulDiv(fiat, 1e18, c.lockedD) / USDC_TO_WAD;
        uint256 usdcBefore = usdc.balanceOf(user2);
        vm.prank(user2);
        uint256 paid = meta.claimFiat(id, fiat);
        assertEq(usdc.balanceOf(user2) - usdcBefore, paid, "the holder received what the door reports");
        assertLe(paid, claim, "never more than the claim");
        DataTypes.Currency memory d = meta.currency(id);
        assertEq(c.sU + c.sLossU - (d.sU + d.sLossU), claim, "the escrow and the cut fell by the whole claim");
    }
}
