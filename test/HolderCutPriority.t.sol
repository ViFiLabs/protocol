// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {HolderCutFixture} from "test/utils/HolderCutFixture.sol";
import {BackingBound} from "test/BackingBound.sol";
import {AYC_ROUNDING_DUST} from "src/MetaVifi.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice A loss that passes the Vault claim and every position closes the currency. These tests pin who bears it
/// from there: the Guarantors' rent first, then the holders of the closed currency's vFiat, in one cut booked at
/// the raise. The priced redeemers' reservation and the manager purse are not cut, and they wait only when the
/// loss passes every claim
contract HolderCutPriorityTest is HolderCutFixture {
    /*  Cyfrin's proof of concept, with the assertions turned round  */

    /// @dev The loss passes the Vault's capital, the raise and the Guarantors' rent and reaches 20,000 USDC into the
    /// holders' claims. The redeemer is paid its whole reservation, and the vFiat holder bears the cut. The
    /// Guarantors' rent is cut first. The manager is paid in full, since the loss does not pass every claim.
    /// @dev Killed by: not booking the holders' cut (the redeemer is frozen and short, the unbooked loss stays
    /// 20,000); by paying a holder's claim in full while the cut is unbooked; by cutting `aResU`.
    function test_poc_theRedeemerIsPaidAtOnceAndTheVfiatHolderBearsTheCut() public {
        _stage(EXPAND, 0, false);
        uint256 owed = vault.maxWithdraw(lp);
        uint256 reservedBefore = meta.aResU();
        uint256 purseBefore = meta.tU();
        assertGt(purseBefore, 0, "not vacuous: the manager has a purse");
        assertGt(meta.currency(id).bU, 0, "not vacuous: the Guarantors have rent");

        _crashInto(HOLDERS_LOSS);

        assertEq(vault.maxWithdraw(lp), owed, "the redeemer can claim all it was owed");
        Snap memory s = _snap();
        (uint256 reserved, uint256 backing, bool lossMarked) = meta.vaultLiquidity();
        assertTrue(lossMarked, "the vault prices again");
        assertEq(backing, reserved, "and its reservation is backed");
        assertLe(s.unbooked, AYC_ROUNDING_DUST, "nothing is left unbooked");
        assertEq(s.aResU, reservedBefore, "the reservation is not cut");
        assertEq(s.tU, purseBefore, "nor is the purse");
        DataTypes.Currency memory c = meta.currency(id);
        assertTrue(c.terminated, "the loss closed the currency");
        assertEq(c.bU, 0, "the rent was cut first, whole");
        assertGt(c.bLossU, 0, "and booked as lost");
        assertApproxEqAbs(c.sLossU, HOLDERS_LOSS, CUT_ROUNDING, "the holders' cut is the loss past the rent");
        assertApproxEqAbs(
            meta.aycMarked(address(adapter)),
            adapter.valuationInUSDC(),
            CUT_ROUNDING,
            "the venue's mark follows what the raise booked, the holders' cut too"
        );

        (uint256 fiatOwed, uint256 fiatPaid) = _claimFiat(user);
        assertEq(fiatPaid, Math.mulDiv(fiatOwed, c.sU, c.sU + c.sLossU), "the holder is paid the share the cut left");
        assertLt(fiatPaid, fiatOwed, "and bears the loss");
        (uint256 rentOwed, uint256 rentPaid) = _claimRent();
        assertGt(rentOwed, 0, "the Guarantor earned rent");
        assertEq(rentPaid, 0, "and the loss took all of it");
        (uint256 feeOwed, uint256 feePaid) = _collect();
        assertEq(feePaid, feeOwed, "the manager is paid in full");

        uint256 lpPaid = _redeemerClaims(lp);
        assertApproxEqAbs(lpPaid, owed, MAX_CLAIM_FRICTION, "and the redeemer is paid what it was owed");
        assertLe(_snap().unbooked, AYC_ROUNDING_DUST, "no payout moved the unbooked loss");
        assertGe(BackingBound.valueAum(meta), BackingBound.mU(meta, ids), "and custody still covers every booked claim");
    }

    /// @dev The redeemer needs no second mark: the raise that books the cut leaves only the Vault's own take
    /// unbooked, and the float holds the reservation on top of it, so a claim in the block of the raise is paid.
    function test_raise_theRedeemerIsClaimableInTheBlockOfTheRaise() public {
        _stage(EXPAND, 0, false);
        uint256 owed = vault.maxWithdraw(lp);
        _venueLoss(_lossIntoTheClaims(HOLDERS_LOSS));

        keeper.markYield(); // the raise

        DataTypes.Currency memory c = meta.currency(id);
        assertTrue(c.terminated, "the raise closed the currency");
        assertApproxEqAbs(c.sLossU, HOLDERS_LOSS, CUT_ROUNDING, "and booked the cut");
        assertApproxEqAbs(_unbooked(), meta.aU() - meta.aResU(), 2, "what stands is the Vault's own take in the float");
        assertEq(vault.maxWithdraw(lp), owed, "the redeemer is claimable at once");
        assertApproxEqAbs(_redeemerClaims(lp), owed, MAX_CLAIM_FRICTION, "and paid");
    }

    /*  two holders: order and time  */

    /// @dev Two holders of one closed currency are paid the same share of their claims, whether they claim at once
    /// or half a year later after a mark with yield, in either order. The share is the one the cut fixed.
    /// @dev Killed by: reading the loss at claim time (the half-year claim sees the yield and is paid a different
    /// share); by paying the claim in full while the cut is unbooked.
    function test_claimFiat_twoHoldersAreCutTheSameShareAtOnceAndHalfAYearLater() public {
        _stage(EXPAND, EXPAND_SECOND, false);
        _crashInto(HOLDERS_LOSS);
        assertApproxEqAbs(meta.currency(id).sLossU, HOLDERS_LOSS, CUT_ROUNDING, "the raise booked the holders' cut");
        (uint256 claimFirst,) = _claimOf(user);
        (uint256 claimSecond,) = _claimOf(user2);
        uint256 expectFirst = _paysOnTheLedger(claimFirst);
        uint256 expectSecond = _paysOnTheLedger(claimSecond);
        assertLt(expectFirst, claimFirst, "not vacuous: the claims carry a loss");

        uint256 snap = vm.snapshotState();
        (, uint256 paidFirst) = _claimFiat(user);
        (, uint256 paidSecond) = _claimFiat(user2);
        assertEq(paidFirst, expectFirst, "at once, the first holder is paid the ledger's share");
        // The claim ahead of it moved the escrow and the cut, so the second claim differs by one floor at most.
        assertApproxEqAbs(paidSecond, expectSecond, 1, "and the second, to the rounding of one floor");

        vm.revertToState(snap);
        vm.warp(block.timestamp + HALF_YEAR);
        _venueGain(adapter.valuationInUSDC() / 50);
        uint256 yield_ = keeper.markYield();
        assertEq(yield_, 0, "the mark finds a gain and books none, with no live currency");
        (, uint256 laterSecond) = _claimFiat(user2);
        (, uint256 laterFirst) = _claimFiat(user);
        assertApproxEqAbs(laterFirst, expectFirst, 1, "half a year later the first holder is paid the same");
        assertEq(laterSecond, expectSecond, "and so is the second, claiming first");
        // The two claims are cut the same share: paid / claim agrees to the floor of each payout.
        assertApproxEqAbs(
            Math.mulDiv(paidFirst, 1e18, claimFirst), Math.mulDiv(paidSecond, 1e18, claimSecond), 1e9, "one share"
        );
    }

    /*  the deep tail: a loss past every claim  */

    /// @dev The loss passes the Vault's capital, the positions, the rent and every holder's claim. Nothing is cut
    /// off the reservation or the purse, so the redeemers wait: two redeemers of one epoch are each paid nothing in
    /// either order, and neither can take from the other. The manager waits too. The holders' claims pay nothing.
    /// A venue recovery then pays everyone.
    /// @dev Killed by: cutting the reservation to cover the tail (the redeemers are paid part); by leaving the
    /// purse payable (the manager is paid ahead of the redeemers).
    function test_deepTail_twoRedeemersOfOneEpochAreFrozenInEitherOrderAndTheHoldersGetNothing() public {
        _stage(EXPAND, 0, true);
        uint256 lpOwed = vault.maxWithdraw(lp);
        uint256 daveOwed = vault.maxWithdraw(dave);
        assertGt(daveOwed, 0, "not vacuous: dave is owed too");
        uint256 reservedBefore = meta.aResU();
        uint256 purseBefore = meta.tU();

        uint256 loss = adapter.valuationInUSDC();
        _venueLoss(loss);
        _markTwice();

        DataTypes.Currency memory c = meta.currency(id);
        assertTrue(c.terminated, "the currency closed");
        assertEq(c.sU, 0, "every holder's claim was cut whole");
        assertEq(c.bU, 0, "and the rent");
        assertGt(_unbooked(), AYC_ROUNDING_DUST, "and a loss is left past every claim");
        assertEq(meta.aResU(), reservedBefore, "the reservation is not cut");
        assertEq(meta.tU(), purseBefore, "nor the purse");
        assertLt(meta.maxDraw(), meta.aResU(), "the float cannot cover the reservation");
        assertEq(vault.maxWithdraw(lp), 0, "so lp is frozen");
        assertEq(vault.maxWithdraw(dave), 0, "and dave");

        bytes memory lpRefused = abi.encodeWithSelector(VifiUSDC.ExceedsClaimable.selector, lpRequested, 0);
        bytes memory daveRefused = abi.encodeWithSelector(VifiUSDC.ExceedsClaimable.selector, daveShares / 2, 0);
        uint256 snap = vm.snapshotState();
        vm.prank(lp);
        vm.expectRevert(lpRefused);
        vault.redeem(lpRequested, lp, lp);
        vm.prank(dave);
        vm.expectRevert(daveRefused);
        vault.redeem(daveShares / 2, dave, dave);
        vm.revertToState(snap);
        vm.prank(dave);
        vm.expectRevert(daveRefused);
        vault.redeem(daveShares / 2, dave, dave);
        vm.prank(lp);
        vm.expectRevert(lpRefused);
        vault.redeem(lpRequested, lp, lp);

        vm.expectRevert(abi.encodeWithSelector(PURSE_WAITS, meta.maxDraw(), meta.aResU()));
        meta.collectManagerFee(feeTo, purseBefore);

        (uint256 claim, uint256 paid) = _claimFiat(user);
        assertGt(claim, 0, "the vFiat holder had a claim");
        assertEq(paid, 0, "and is paid nothing");
        assertEq(meta.aResU(), reservedBefore, "no claim moved the reservation");

        // The freeze does not lapse with time, and lifts the moment custody covers the reservation again.
        vm.warp(block.timestamp + 30 days);
        keeper.markYield();
        assertEq(vault.maxWithdraw(lp), 0, "time frees nobody");
        _venueGain(loss + 1e6);
        keeper.markYield();
        assertApproxEqAbs(_redeemerClaims(lp), lpOwed, MAX_CLAIM_FRICTION, "a recovery pays lp");
        assertApproxEqAbs(_redeemerClaims(dave), daveOwed, MAX_CLAIM_FRICTION, "and dave");
        (, uint256 feePaid) = _collect();
        assertEq(feePaid, purseBefore, "and the manager");
    }

    /*  a partial epoch  */

    /// @dev lp claims part of its reservation before the loss. The raise cuts the holders, and lp is paid the
    /// rest of the reservation at once. The reservation falls only by what lp took.
    function test_raise_aPartlyClaimedEpochIsPaidItsRemainderAtOnce() public {
        _stage(EXPAND, 0, false);
        uint256 owed = vault.maxWithdraw(lp);
        uint256 firstShares = vault.maxRedeem(lp) / 3;
        vm.prank(lp);
        vault.redeem(firstShares, lp, lp);
        uint256 remaining = vault.maxWithdraw(lp);
        assertGt(remaining, 0, "not vacuous: part of the epoch is left");
        assertLt(remaining, owed, "and part was taken");
        uint256 reservedBefore = meta.aResU();

        _crashInto(HOLDERS_LOSS);

        assertEq(meta.aResU(), reservedBefore, "the loss left the reservation alone");
        assertApproxEqAbs(meta.currency(id).sLossU, HOLDERS_LOSS, CUT_ROUNDING, "the holders bore it");
        assertEq(vault.maxWithdraw(lp), remaining, "and lp can claim the whole remainder");
        assertApproxEqAbs(_redeemerClaims(lp), remaining, MAX_CLAIM_FRICTION, "which is paid");
    }

    /*  later events leave the cut where it is  */

    /// @dev A second loss after the cut is booked by its own raise, on top of the first. The first cut is not
    /// reduced, and the redeemer is still paid at once.
    function test_raise_aSecondLossAddsToTheCutAndNeverReducesIt() public {
        _stage(EXPAND, 0, false);
        uint256 owed = vault.maxWithdraw(lp);
        _crashInto(HOLDERS_LOSS / 2);
        DataTypes.Currency memory first = meta.currency(id);
        assertApproxEqAbs(first.sLossU, HOLDERS_LOSS / 2, CUT_ROUNDING, "the first cut");

        uint256 second = HOLDERS_LOSS / 4;
        _venueLoss(second);
        _markTwice();

        DataTypes.Currency memory later = meta.currency(id);
        assertApproxEqAbs(later.sLossU, first.sLossU + second, CUT_ROUNDING, "the second loss is cut on top");
        assertEq(later.sU + later.sLossU, first.sU + first.sLossU, "and the escrow and the cut still sum to the claims");
        assertLe(_unbooked(), AYC_ROUNDING_DUST, "nothing is left unbooked");
        assertEq(vault.maxWithdraw(lp), owed, "and the redeemer is still claimable in full");
    }

    /// @dev A venue recovery after the cut does not give the cut back: the recovered dollars are slack, and a
    /// holder is paid the share the cut fixed.
    function test_claimFiat_aRecoveryAfterTheCutDoesNotChangeTheShare() public {
        _stage(EXPAND, 0, false);
        _crashInto(HOLDERS_LOSS);
        DataTypes.Currency memory before_ = meta.currency(id);
        assertApproxEqAbs(before_.sLossU, HOLDERS_LOSS, CUT_ROUNDING, "the raise booked the holders' cut");
        (uint256 claim,) = _claimOf(user);
        uint256 expected = _paysOnTheLedger(claim);
        assertLt(expected, claim, "not vacuous: the claim carries a loss");

        _venueGain(HOLDERS_LOSS);
        keeper.markYield();

        DataTypes.Currency memory after_ = meta.currency(id);
        assertEq(after_.sLossU, before_.sLossU, "the cut stays");
        assertEq(after_.sU, before_.sU, "and so does what the holders are owed");
        (, uint256 paid) = _claimFiat(user);
        assertEq(paid, expected, "the holder is paid the share the cut fixed, not more");
        assertGe(BackingBound.valueAum(meta), BackingBound.mU(meta, ids), "the recovery is slack above the books");
    }

    /*  the manager purse waits with the reservation  */

    /// @dev Until the loss passes every claim, the purse is paid. A loss that leaves the float short of the
    /// reservation stops it, and a recovery restarts it.
    function test_collectManagerFee_isPaidInsideTheClaimsAndWaitsPastThem() public {
        _stage(EXPAND, 0, true);
        uint256 purse = meta.tU();
        uint256 snap = vm.snapshotState();

        _crashInto(HOLDERS_LOSS);
        assertGe(meta.maxDraw(), meta.aResU(), "a loss inside the claims leaves the reservation covered");
        (, uint256 paid) = _collect();
        assertEq(paid, purse, "so the manager is paid");

        vm.revertToState(snap);
        _venueLoss(adapter.valuationInUSDC());
        _markTwice();
        assertLt(meta.maxDraw(), meta.aResU(), "a loss past every claim does not");
        vm.expectRevert(abi.encodeWithSelector(PURSE_WAITS, meta.maxDraw(), meta.aResU()));
        meta.collectManagerFee(feeTo, purse);
        assertEq(meta.tU(), purse, "and the purse is untouched");
    }
}
