// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {VifiUSDCFixture} from "test/VifiUSDC.t.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {Errors} from "src/utils/Errors.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";

contract VifiUSDCReviewTest is VifiUSDCFixture {
    function _redeemMax(address who) internal returns (uint256) {
        uint256 shares = vault.maxRedeem(who);
        vm.prank(who);
        return vault.redeem(shares, who, who);
    }

    function test_mint_exactSharesWithFeesAndAssetDust() public {
        _deposit(alice, 1_000e6);
        vault.setFees(100, 0, 0, 0);
        uint256 shares = 1e18 + 1;
        uint256 quote = vault.previewMint(shares);
        uint256 before = usdc.balanceOf(bob);
        vm.prank(bob);
        uint256 spent = vault.mint(shares, bob);
        assertEq(vault.balanceOf(bob), shares);
        assertEq(spent, quote);
        assertEq(before - usdc.balanceOf(bob), spent);
        assertEq(metaVifi.purse(), (spent + 99) / 100);
        assertEq(usdc.balanceOf(address(vault)), 0);
    }

    function test_mint_roundsUpToRawUSDCWithFeesOff() public {
        uint256 shares = 1e18 + 1;
        assertEq(vault.previewMint(shares), 1e6 + 1);
        vm.prank(alice);
        assertEq(vault.mint(shares, alice), 1e6 + 1);
        assertEq(vault.balanceOf(alice), shares);
    }

    function test_fuzz_mint_exactSharesAndMinimumGrossCost(uint256 shares, uint16 fee) public {
        shares = bound(shares, 1e18, 10_000e18);
        fee = uint16(bound(fee, 0, 100));
        _deposit(alice, 1_000e6);
        metaVifi.seedBook(333e6);
        vault.setFees(fee, 0, 0, 0);
        uint256 quote = vault.previewMint(shares);
        assertGe(vault.previewDeposit(quote), shares, "gross payment covers target");
        assertLt(vault.previewDeposit(quote - 1), shares, "one less asset unit cannot cover target");
        vm.prank(bob);
        assertEq(vault.mint(shares, bob), quote);
        assertEq(vault.balanceOf(bob), shares);
    }

    function test_deposit_roundsTheFeeUpToOneRawUnit() public {
        _deposit(alice, 100e6);
        vault.setFees(25, 0, 0, 0);
        assertEq(vault.previewDeposit(1), 0);
        assertEq(vault.previewDeposit(400), 399e12);

        vm.prank(bob);
        vm.expectRevert(VifiUSDC.ZeroShares.selector);
        vault.deposit(1, bob);

        uint256 preview = vault.previewDeposit(399);
        assertEq(_deposit(bob, 399), 398e12);
        assertEq(preview, vault.balanceOf(bob));
        assertEq(metaVifi.purse(), 1);
    }

    function test_fuzz_entryAndExitFeesRoundUp(uint256 assets, uint256 batchAssets, uint16 entry, uint16 exitFee)
        public
    {
        _deposit(alice, 100e6);
        assets = bound(assets, 2, 100e6);
        batchAssets = bound(batchAssets, 1, 100e6);
        entry = uint16(bound(entry, 0, 100));
        exitFee = uint16(bound(exitFee, 0, 100));
        vault.setFees(entry, exitFee, 0, 0);

        uint256 expectedEntry = (assets * entry + 9_999) / 10_000;
        uint256 preview = vault.previewDeposit(assets);
        assertEq(_deposit(bob, assets), preview);
        assertEq(metaVifi.purse(), expectedEntry);

        _request(alice, batchAssets * 1e12);
        _fulfilNext();
        (,,,, uint256 obligation, uint256 paid) = vault.epochAt(1);
        uint256 expectedExit = (batchAssets * exitFee + 9_999) / 10_000;
        assertEq(obligation, batchAssets - expectedExit);
        assertEq(paid, obligation);
        assertEq(metaVifi.purse(), expectedEntry + expectedExit);
    }

    function test_exitFee_zeroesAOneUnitObligationAndLetsTheQueueAdvance() public {
        _deposit(alice, 100e6);
        vault.setFees(0, 25, 0, 0);
        _request(alice, 1e12);
        _fulfilNext();
        (,,,, uint256 obligation, uint256 paid) = vault.epochAt(1);
        assertEq(obligation, 0);
        assertEq(paid, 0);
        assertEq(metaVifi.purse(), 1);
        assertEq(metaVifi.aResU(), 0);
        assertEq(vault.settlementEpochIndex(), 2);
        assertEq(vault.claimableRedeemRequest(1, alice), 0);
    }

    function test_mint_accruesTimeFeesBeforePricing() public {
        _deposit(alice, 1_000e6);
        vault.setFees(100, 0, 200, 0);
        vm.warp(block.timestamp + 365 days);
        uint256 quoted = vault.previewMint(10e18 + 1);
        vm.prank(bob);
        uint256 spent = vault.mint(10e18 + 1, bob);
        assertLe(spent, quoted);
        assertEq(vault.balanceOf(bob), 10e18 + 1);
        assertGe(metaVifi.purse(), 20e6);
    }

    function test_deposit_eventIncludesGrossPayment() public {
        vault.setFees(100, 0, 0, 0);
        uint256 expected = vault.previewDeposit(100e6);
        vm.expectEmit(true, true, false, true, address(vault));
        emit IERC4626.Deposit(alice, alice, 100e6, expected);
        _deposit(alice, 100e6);
    }

    function test_setFees_doesNotChargePrincipalOnActivation() public {
        _deposit(alice, 1_000e6);
        vault.setFees(0, 0, 0, 2_000);
        vm.warp(block.timestamp + 1 days);
        _deposit(bob, 1e6);
        assertEq(metaVifi.purse(), 0);
    }

    function test_setFees_marksBeforeEnablingThePerformanceFee() public {
        _deposit(alice, 1_000e6);
        metaVifi.setUnmarkedGain(100e6);
        uint256 initial = vm.snapshotState();

        metaVifi.markYield();
        vault.setFees(0, 0, 0, 2_000);
        uint256 markedPrice = vault.sharePrice();
        _deposit(bob, 1e6);
        uint256 markedFirstFee = metaVifi.purse();
        assertEq(markedFirstFee, 0);

        assertTrue(vm.revertToState(initial));
        vault.setFees(0, 0, 0, 2_000);
        assertEq(metaVifi.unmarkedGain(), 0);
        assertEq(vault.sharePrice(), markedPrice);
        _deposit(bob, 1e6);
        assertEq(metaVifi.purse(), markedFirstFee);

        metaVifi.setUnmarkedGain(50e6);
        _deposit(bob, 1e6);
        assertApproxEqAbs(metaVifi.purse(), 10e6, 1);
    }

    function test_setFees_accruesUnmarkedYieldAtTheOldPerformanceRate() public {
        _deposit(alice, 1_000e6);
        vault.setFees(0, 0, 0, 1_000);
        metaVifi.setUnmarkedGain(100e6);

        vault.setFees(0, 0, 0, 2_000);

        assertEq(metaVifi.unmarkedGain(), 0);
        assertApproxEqAbs(metaVifi.purse(), 10e6, 1);
        uint256 bookedFee = metaVifi.purse();
        _deposit(bob, 1e6);
        assertEq(metaVifi.purse(), bookedFee);
    }

    function test_setFees_marksYieldAndFundsThePricedEpochBeforeBookingFees() public {
        _deposit(alice, 1_000e6);
        vault.setFees(0, 100, 0, 1_000);
        _request(alice, 100e18);
        metaVifi.setDeliverableCap(40e6, true);
        _fulfilNext();

        (,,, uint256 struckPrice, uint256 obligation, uint256 paid) = vault.epochAt(1);
        assertEq(obligation, 99e6);
        assertEq(paid, 40e6);
        assertEq(vault.pendingManagerFees(), 1e6);

        metaVifi.setDeliverableCap(60e6, true);
        metaVifi.setUnmarkedGain(100e6);
        vault.setFees(0, 100, 0, 2_000);

        (,,, uint256 priceAfter, uint256 obligationAfter, uint256 paidAfter) = vault.epochAt(1);
        assertEq(metaVifi.unmarkedGain(), 0);
        assertEq(priceAfter, struckPrice);
        assertEq(obligationAfter, obligation);
        assertEq(vault.outstandingObligationTotal(), obligation);
        assertEq(paidAfter, 60e6);
        assertEq(metaVifi.aResU(), paidAfter);
        assertEq(vault.settlementEpochIndex(), 1);
        assertEq(metaVifi.purse(), 0);

        uint256 pending = vault.pendingManagerFees();
        assertApproxEqAbs(pending, 11e6, 1, "the exit fee plus performance at the old rate");
        metaVifi.setDeliverableCap(obligation + pending, true);
        vault.fund();
        (,,,,, paidAfter) = vault.epochAt(1);
        assertEq(paidAfter, obligation);
        assertEq(vault.settlementEpochIndex(), 2);
        assertEq(vault.pendingManagerFees(), 0);
        assertEq(metaVifi.purse(), pending);
    }

    function test_setFees_refusesWhileALossAwaitsMarking() public {
        _deposit(alice, 100e6);
        metaVifi.setUnbookedLoss(5e6);

        vm.expectRevert(Errors.Vault__LossNotMarked.selector);
        vault.setFees(25, 25, 0, 2_000);

        assertEq(metaVifi.marks(), 1);
        assertEq(metaVifi.purse(), 0);
        metaVifi.setUnbookedLoss(0);
        vault.setFees(25, 25, 0, 2_000);
        assertEq(metaVifi.marks(), 2);
    }

    function test_setFees_keepsTheEarlierHighWaterMarkDuringADrawdown() public {
        _deposit(alice, 1_000e6);
        vault.setFees(0, 0, 0, 2_000);
        metaVifi.setUnmarkedGain(100e6);
        _deposit(bob, 1e6);
        uint256 bookedFee = metaVifi.purse();
        vault.setFees(0, 0, 0, 0);
        metaVifi.markNav(-int256(50e6));
        metaVifi.setUnmarkedGain(20e6);

        vault.setFees(0, 0, 0, 2_000);

        metaVifi.setUnmarkedGain(20e6);
        _deposit(bob, 1e6);
        assertEq(metaVifi.purse(), bookedFee);
    }

    function test_setFees_beforeFirstDepositDoesNotChargePrincipal() public {
        vault.setFees(0, 0, 0, 2_000);
        assertEq(metaVifi.marks(), 0);
        _deposit(alice, 1_000e6);
        vm.warp(block.timestamp + 1 days);
        _deposit(bob, 1e6);
        assertEq(metaVifi.purse(), 0);
    }

    function test_performanceFee_onlyChargesNewGains() public {
        _deposit(alice, 1_000e6);
        vault.setFees(0, 0, 0, 2_000);
        metaVifi.seedBook(100e6);
        vm.warp(block.timestamp + 1 days);
        _deposit(bob, 1e6);
        uint256 firstFee = metaVifi.purse();
        assertApproxEqAbs(firstFee, 20e6, 1);
        metaVifi.markNav(-int256(50e6));
        vm.warp(block.timestamp + 1 days);
        _deposit(bob, 1e6);
        metaVifi.markNav(int256(50e6));
        vm.warp(block.timestamp + 1 days);
        _deposit(bob, 1e6);
        assertEq(metaVifi.purse(), firstFee, "recovery is not a new peak");
    }

    function test_performanceFee_newCohortHasItsOwnBaseline() public {
        _deposit(alice, 1_000e6);
        vault.setFees(0, 0, 0, 2_000);
        _request(alice, vault.balanceOf(alice));
        _fulfilNext();
        _redeemMax(alice);
        assertEq(vault.totalSupply(), 0);
        metaVifi.seedBook(1e6); // Equity can return while supply is zero.
        _deposit(bob, 1_000e6);
        vm.warp(block.timestamp + 1 days);
        _deposit(carol, 1e6);
        assertEq(metaVifi.purse(), 0);
    }

    function test_claim_skipsAttackerDustInAnotherController() public {
        _deposit(alice, 100e6);
        _deposit(bob, 100e6);
        vm.prank(bob);
        vault.requestRedeem(1, alice, bob);
        _fulfilNext();
        uint256 later = _request(alice, 50e18);
        while (vault.settlementEpochIndex() <= later) _fulfilNext();
        assertEq(vault.claimableRedeemRequest(1, alice), 0);
        assertGt(vault.maxRedeem(alice), 0);
        assertGt(_redeemMax(alice), 0);
    }

    function test_claim_skipsZeroObligationBeforeLaterClaim() public {
        _deposit(alice, 100e6);
        _request(alice, vault.balanceOf(alice));
        metaVifi.writeDownVaultClaim(100e6);
        _fulfilNext();
        vault.clearDust(alice);
        assertEq(vault.outstandingObligationTotal(), 0);
        _deposit(alice, 100e6);
        uint256 later = _request(alice, vault.balanceOf(alice));
        while (vault.settlementEpochIndex() <= later) _fulfilNext();
        assertGt(vault.maxWithdraw(alice), 0);
    }

    function test_claim_releasesRoundingResidueOnFinalDischarge() public {
        _deposit(alice, 3e6);
        vm.prank(alice);
        vault.transfer(bob, 2e18);
        _request(alice, 1e18);
        _request(bob, 2e18);
        metaVifi.writeDownVaultClaim(1e6);
        _fulfilNext();
        (,,,, uint256 obligation, uint256 paid) = vault.epochAt(1);
        assertEq(obligation, 2e6);
        vm.prank(alice);
        uint256 a = vault.redeem(1e18, alice, alice);
        vm.prank(bob);
        uint256 b = vault.redeem(2e18, bob, bob);
        assertEq(a + b, paid - 1);
        assertEq(vault.outstandingObligationTotal(), 0);
        assertEq(metaVifi.aResU(), 0);
        assertEq(metaVifi.aU(), 1, "residue stays protocol-side");
    }

    function test_claim_partialFundingDoesNotPublishZeroAssetClaims() public {
        _deposit(alice, 100e6);
        _deposit(bob, 100e6);
        _request(alice, 100e18);
        _request(bob, 100e18);
        metaVifi.setDeliverableCap(1, true);
        _fulfilNext();
        assertEq(vault.maxWithdraw(alice), 0);
        assertEq(vault.maxRedeem(alice), 0);
        metaVifi.setDeliverableCap(0, false);
        vault.fund();
        assertGt(vault.maxRedeem(alice), 0, "temporary zero payout did not discard the claim");
    }

    function test_claim_partialFundingClosesFundedAndUnfundedResidue() public {
        _deposit(alice, 3e6);
        vm.prank(alice);
        vault.transfer(bob, 2e18);
        _request(alice, 1e18);
        _request(bob, 2e18);
        metaVifi.writeDownVaultClaim(1e6);
        metaVifi.setDeliverableCap(2e6 - 1, true);
        _fulfilNext();
        uint256 delivered = _redeemMax(alice) + _redeemMax(bob);
        assertEq(delivered, 2e6 - 2);
        assertEq(vault.outstandingObligationTotal(), 2);
        vault.clearDust(alice);
        vault.clearDust(bob);
        assertEq(vault.outstandingObligationTotal(), 0);
        assertEq(metaVifi.aResU(), 0);
        assertEq(vault.settlementEpochIndex(), 2);
        assertEq(metaVifi.aU(), 2, "funded and unfunded dust remain protocol-side");
    }

    function test_fulfillEpoch_refusesUnbookedLossThenUsesCorrectedNAV() public {
        _deposit(alice, 100e6);
        _request(alice, 50e18);
        metaVifi.setUnbookedLoss(20e6);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vm.expectRevert(Errors.Vault__LossNotMarked.selector);
        vault.fulfillEpoch();
        assertEq(vault.totalSupply(), 100e18, "failed strike did not burn shares");
        metaVifi.markLoss();
        vault.fulfillEpoch();
        (,,, uint256 price, uint256 obligation,) = vault.epochAt(1);
        assertApproxEqAbs(price, 0.8e18, 2e9);
        assertApproxEqAbs(obligation, 40e6, 1);
    }

    /// @dev Every door that strikes a price closes while a venue is frozen. A request strikes
    /// nothing, so it stays open, and all three doors open again when the freeze ends.
    function test_frozenVenue_closesFulfilDepositAndMint() public {
        _deposit(alice, 100e6);
        _request(alice, 50e18);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        uint256 held = 20e6;
        metaVifi.setAycFrozenHeld(held);

        bytes memory frozen = abi.encodeWithSelector(Errors.AYC__VenueFrozen.selector, held);
        vm.expectRevert(frozen);
        vault.fulfillEpoch();
        vm.expectRevert(frozen);
        vault.deposit(10e6, bob);
        vm.expectRevert(frozen);
        vault.mint(10e18, bob);
        assertEq(vault.maxDeposit(bob), 0);
        assertEq(vault.maxMint(bob), 0);
        _request(alice, 10e18);

        metaVifi.setAycFrozenHeld(0);
        vault.fulfillEpoch();
        assertGt(_deposit(bob, 10e6), 0);
    }

    /// @dev Ruled 2026-10-06: a struck, funded, unclaimed obligation is the Vault's LAST stage. A
    /// loss the unreserved float and the rest of the Vault claim can absorb never reaches it, so
    /// once the mark books the loss every claim is live again, with no new cash needed.
    function test_loss_sparesTheReservationAndClaimsStayLive() public {
        _deposit(alice, 100e6);
        _deposit(bob, 100e6);
        _request(alice, 100e18);
        _request(bob, 50e18);
        _fulfilNext();
        vm.prank(alice);
        vault.redeem(25e18, alice, alice);
        uint256 reserved = metaVifi.aResU();
        metaVifi.seedBook(100e6);
        metaVifi.setUnbookedLoss(60e6);
        assertEq(vault.maxRedeem(alice), 0, "an unbooked loss holds claims until the mark");
        metaVifi.markLoss();
        assertEq(metaVifi.aResU(), reserved, "the reservation took none of the loss");
        assertGe(metaVifi.aU(), metaVifi.aResU(), "the reservation never exceeds the float");
        assertGt(vault.maxRedeem(alice), 0, "claims are live once the loss is booked");
        _redeemMax(alice);
        _redeemMax(bob);
        assertEq(vault.outstandingObligationTotal(), 0);
        assertEq(metaVifi.aResU(), 0);
    }

    /// @dev Past the whole Vault claim there is no stage to book the rest, so it stays
    /// unbooked and custody holds the reservation's draw back by it, until backing returns.
    function test_loss_pastTheVaultClaimHoldsTheReservationUntilBackingReturns() public {
        _deposit(alice, 100e6);
        _deposit(bob, 100e6);
        _request(alice, 100e18);
        _request(bob, 50e18);
        _fulfilNext();
        uint256 obligation = vault.outstandingObligationTotal();
        metaVifi.seedBook(10e6);
        metaVifi.setUnbookedLoss(100e6); // free float 50 + book 10, so 40 is past the Vault claim
        metaVifi.markLoss();
        assertEq(metaVifi.unbookedLoss(), 40e6, "fixture: a shortfall past the Vault claim");
        assertEq(vault.maxRedeem(alice), 0, "claims wait while custody cannot cover the reservation");
        assertEq(vault.outstandingObligationTotal(), obligation, "the struck obligation is unchanged");
        // No deposit can price here -- the remaining equity is zero -- so the backing returns when
        // the venue recovers what the shortfall said it had lost.
        metaVifi.setUnbookedLoss(0);
        assertGt(vault.maxRedeem(alice), 0);
        _redeemMax(alice);
        _redeemMax(bob);
        assertEq(vault.outstandingObligationTotal(), 0);
    }

    function test_loss_multipleFundedEpochsResumeAtFixedPrices() public {
        _deposit(alice, 400e6);
        _request(alice, 100e18);
        _fulfilNext();
        uint256 second = _request(alice, 100e18);
        while (vault.settlementEpochIndex() <= second) _fulfilNext();
        (,,, uint256 firstPrice,,) = vault.epochAt(1);
        (,,, uint256 secondPrice,,) = vault.epochAt(uint64(second));
        metaVifi.seedBook(100e6);
        metaVifi.setUnbookedLoss(350e6); // free float 200 + book 100, so 50 is past the Vault claim
        metaVifi.markLoss();
        assertEq(vault.claimableRedeemRequest(1, alice), 0);
        assertEq(vault.claimableRedeemRequest(second, alice), 0);
        // Past the Vault claim the remaining holders' equity is zero, so no deposit can price; the
        // backing returns when the venue recovers what the unbooked shortfall said it had lost.
        metaVifi.setUnbookedLoss(0);
        (,,, uint256 firstAfter,,) = vault.epochAt(1);
        (,,, uint256 secondAfter,,) = vault.epochAt(uint64(second));
        assertEq(firstAfter, firstPrice);
        assertEq(secondAfter, secondPrice);
        assertGt(vault.claimableRedeemRequest(second, alice), 0);
    }

    function test_maximumViews_zeroDuringPauseAndResumeAtExpiry() public {
        _deposit(alice, 100e6);
        _request(alice, 50e18);
        _fulfilNext();
        uint256 expiry = block.timestamp + 1 days;
        vm.mockCall(address(metaVifi), abi.encodeWithSignature("pausedUntil()"), abi.encode(expiry));
        assertEq(vault.maxDeposit(bob), 0);
        assertEq(vault.maxMint(bob), 0);
        assertEq(vault.maxRedeem(alice), 0);
        assertEq(vault.maxWithdraw(alice), 0);
        vm.warp(expiry);
        assertGt(vault.maxDeposit(bob), 0);
        assertGt(vault.maxMint(bob), 0);
        assertGt(vault.maxRedeem(alice), 0);
        assertGt(vault.maxWithdraw(alice), 0);
    }

    /// @dev Ruled 2026-10-06: the roll is constant-cost. However long the vault sat idle it opens
    /// ONE epoch at the next cutoff on the fixed grid, so no backlog ever shuts the entry points.
    function test_rollOpenEpoch_longIdleStretchOpensOneEpochOnTheGrid() public {
        (uint64 cutoff,,,,,) = vault.epochAt(1);
        vm.warp(cutoff + 100 * EPOCH_LENGTH);
        assertGt(vault.maxDeposit(alice), 0, "an idle stretch does not close deposits");

        uint256 gasBefore = gasleft();
        uint64 open = vault.rollOpenEpoch();
        uint256 used = gasBefore - gasleft();

        (uint64 opened, uint64 eligible,,,,) = vault.epochAt(open);
        assertEq(open, 2, "the idle stretch opened more than one epoch");
        assertLt(used, 100_000, "the roll cost grew with the idle stretch");
        assertEq(opened, cutoff + 101 * EPOCH_LENGTH, "the open epoch is not at the next grid cutoff");
        assertEq(eligible, opened + COOLDOWN, "eligibility not cooldown past cutoff");
        uint256 id = _requestAfterDeposit();
        assertEq(id, 2, "a request after the idle stretch joins the one open epoch");
    }

    function _requestAfterDeposit() internal returns (uint256) {
        _deposit(alice, 1e6);
        return _request(alice, vault.balanceOf(alice));
    }

    function test_rollOpenEpoch_timingChangeKeepsOpenDeadlines() public {
        (uint64 cutoff, uint64 eligible,,,,) = vault.epochAt(1);
        vault.setEpochTiming(1 days, 2 days);
        (uint64 unchangedCutoff, uint64 unchangedEligible,,,,) = vault.epochAt(1);
        assertEq(unchangedCutoff, cutoff);
        assertEq(unchangedEligible, eligible);
        vm.warp(cutoff);
        vault.rollOpenEpoch();
        (uint64 nextCutoff, uint64 nextEligible,,,,) = vault.epochAt(2);
        assertEq(nextCutoff, cutoff + 2 days);
        assertEq(nextEligible, nextCutoff + 1 days);
    }

    function test_vault_bytecodeSize() public {
        uint256 size = address(vault).code.length;
        assertLe(size, 24_576);
        vm.snapshotValue("VifiUSDC bytecode size", size);
    }

    function test_vault_lifecycle_gas() public {
        vault.setFees(0, 0, 0, 0);
        vm.snapshotGasLastCall("VifiUSDC.setFees");
        vault.setEpochTiming(COOLDOWN, EPOCH_LENGTH);
        vm.snapshotGasLastCall("VifiUSDC.setEpochTiming");
        vm.prank(alice);
        vault.setOperator(bob, true);
        vm.snapshotGasLastCall("VifiUSDC.setOperator");
        _deposit(alice, 100e6);
        vm.snapshotGasLastCall("VifiUSDC.deposit");
        vm.prank(bob);
        vault.mint(100e18, bob);
        vm.snapshotGasLastCall("VifiUSDC.mint");
        _request(alice, 50e18);
        vm.snapshotGasLastCall("VifiUSDC.requestRedeem");
        _fulfilNext();
        vm.snapshotGasLastCall("VifiUSDC.fulfillEpoch");
        vault.fund();
        vm.snapshotGasLastCall("VifiUSDC.fund");
        vm.prank(alice);
        vault.withdraw(10e6, alice, alice);
        vm.snapshotGasLastCall("VifiUSDC.withdraw");
        _redeemMax(alice);
        vm.snapshotGasLastCall("VifiUSDC.redeem");
        vault.clearDust(alice);
        vm.snapshotGasLastCall("VifiUSDC.clearDust");
        vault.rollOpenEpoch();
        vm.snapshotGasLastCall("VifiUSDC.rollOpenEpoch");
    }

    /// @dev With the float pushed to a hub, epoch 1's reservation holds
    /// every free dollar, and a fee booked AT the strike reverted epoch 2's fulfilment. Fees now
    /// queue behind the redeemers: the strike always prices, the fee waits as pending, and it
    /// books once new cash has funded the epoch it was charged on.
    function test_exitFee_neverBlocksALaterStrike() public {
        vault.setFees(25, 25, 0, 0);
        _deposit(alice, 1_000e6);
        metaVifi.pushToBook(897_500_000); // the float left after the push is 100 USDC
        _request(alice, 100e18);
        _fulfilNext();
        (,,,, uint256 firstObligation, uint256 firstPaid) = vault.epochAt(1);
        assertEq(firstPaid, firstObligation, "fixture: epoch 1 holds the float");

        uint256 second = _request(alice, 100e18);
        while (vault.settlementEpochIndex() < second) _fulfilNext();
        uint256 netPrice = vault.sharePrice();
        _fulfilNext();

        (,,, uint256 pE, uint256 obligation, uint256 paid) = vault.epochAt(uint64(second));
        assertEq(pE, netPrice, "the second strike excludes the funded first obligation");
        assertEq(vault.outstandingObligationTotal(), firstObligation + obligation);
        assertLt(paid, obligation, "and waits for cash under the delay rule");
        assertGt(vault.pendingManagerFees(), 0, "its exit fee waits behind it");

        uint256 purseBefore = metaVifi.purse();
        _deposit(bob, 500e6);
        (,,,, uint256 obligationAfter, uint256 paidAfter) = vault.epochAt(uint64(second));
        assertEq(paidAfter, obligationAfter, "new cash funded the redeemers first");
        assertEq(vault.pendingManagerFees(), 0, "and then booked the fees");
        assertGt(metaVifi.purse(), purseBefore, "the purse received them");
    }

    /// @dev A time fee that the free float cannot cover carries forward instead of reverting the
    /// touch that accrued it, and the share price nets it while it waits.
    function test_timeFee_carriesForwardWhenTheFloatIsSpokenFor() public {
        vault.setFees(0, 0, 200, 0);
        _deposit(alice, 1_000e6);
        metaVifi.pushToBook(900e6);
        _request(alice, 100e18);
        _fulfilNext(); // epoch 1 reserves the remaining float
        vm.warp(block.timestamp + 30 days);
        uint256 priceBefore = vault.sharePrice();

        vault.setFees(0, 0, 200, 0); // a touch that accrues the elapsed management fee

        uint256 pending = vault.pendingManagerFees();
        assertGt(pending, 0, "the fee is owed and waiting");
        assertLt(vault.sharePrice(), priceBefore, "the price nets the fee while it waits");
        _deposit(bob, 100e6);
        assertEq(vault.pendingManagerFees(), 0, "booked once the float can cover it");
    }

    /*·································· mark before pricing ································*/

    /// @dev 2026-10-08 audit finding 2/4: a deposit refuses while a loss is unbooked, as the strike
    /// does, and the max views say so rather than inviting a call that reverts.
    function test_deposit_refusesUnbookedLoss() public {
        _deposit(alice, 100e6);
        metaVifi.setUnbookedLoss(20e6);
        assertEq(vault.maxDeposit(bob), 0, "maxDeposit is zero while a loss is unbooked");
        assertEq(vault.maxMint(bob), 0, "maxMint is zero while a loss is unbooked");
        vm.prank(bob);
        vm.expectRevert(Errors.Vault__LossNotMarked.selector);
        vault.deposit(10e6, bob);
        vm.prank(bob);
        vm.expectRevert(Errors.Vault__LossNotMarked.selector);
        vault.mint(10e18, bob);
        metaVifi.markLoss();
        assertEq(vault.maxDeposit(bob), type(uint256).max, "open again once the loss is booked");
        _deposit(bob, 10e6);
    }

    /// @dev Audit finding 19 (fizz SP-16): a deposit books the venue's unmarked gain before it
    /// prices, so the depositor buys in at the post-gain price and cannot take a slice of yield
    /// the existing holders earned.
    function test_deposit_booksTheUnmarkedGainBeforePricing() public {
        _deposit(alice, 100e6);
        metaVifi.setUnmarkedGain(10e6);
        uint256 preview = vault.previewDeposit(110e6);
        uint256 shares = _deposit(bob, 110e6);
        assertEq(metaVifi.marks(), 2, "each deposit ran the mark");
        assertEq(metaVifi.unmarkedGain(), 0, "the gain is booked");
        assertApproxEqRel(shares, 100e18, 1e9, "bob buys at 1.10, not 1.00");
        assertEq(shares, preview, "the preview counted the gain");
        assertApproxEqAbs(vault.convertToAssets(vault.balanceOf(alice)), 110e6, 1, "alice keeps her yield");
    }

    /// @dev Audit finding 14: the strike books the unmarked gain before it prices, so the batch is
    /// paid its share of it rather than leaving it with the stayers.
    function test_fulfillEpoch_booksTheUnmarkedGainBeforeTheStrike() public {
        _deposit(alice, 100e6);
        _request(alice, 50e18);
        metaVifi.setUnmarkedGain(20e6);
        _fulfilNext();
        (,,, uint256 price, uint256 obligation,) = vault.epochAt(1);
        assertApproxEqAbs(price, 1.2e18, 2e9, "struck on the marked NAV");
        assertApproxEqAbs(obligation, 60e6, 1);
    }

    /// @dev ERC-4626: `previewDeposit` is no more than what `deposit` mints, and `previewMint` no
    /// less than what `mint` charges, with a gain the call's own mark books in between.
    function test_fuzz_previews_boundTheMarkedCall(uint256 gain, uint256 assets, uint256 shares) public {
        _deposit(alice, 100e6);
        gain = bound(gain, 0, 1_000e6);
        assets = bound(assets, 1e6, 1_000_000e6);
        shares = bound(shares, 1e18, 1_000_000e18);
        metaVifi.setUnmarkedGain(gain);
        uint256 snap = vm.snapshotState();
        uint256 previewShares = vault.previewDeposit(assets);
        _fund(bob, assets);
        assertLe(previewShares, _deposit(bob, assets), "previewDeposit <= deposit");
        vm.revertToState(snap);
        uint256 previewAssets = vault.previewMint(shares);
        _fund(bob, previewAssets);
        vm.prank(bob);
        assertGe(previewAssets, vault.mint(shares, bob), "previewMint >= mint");
    }

    /*······························ deficit, funding and fee fixes ····························*/

    /// @dev Audit findings 10/11 (fizz SP-03): with every share redeemed and the struck obligation
    /// above the NAV, a new deposit would pay the old redeemers. It refuses, and the max views say so.
    function test_deposit_refusesWhileObligationsExceedNavAtZeroSupply() public {
        _deposit(alice, 100e6);
        _request(alice, vault.balanceOf(alice));
        metaVifi.setDeliverableCap(0, true); // struck, not yet funded
        _fulfilNext();
        assertEq(vault.totalSupply(), 0);
        metaVifi.pushToBook(50e6);
        metaVifi.markNav(-int256(10e6)); // NAV 90 against an obligation of 100
        assertEq(vault.maxDeposit(bob), 0, "maxDeposit is zero in a deficit");
        assertEq(vault.maxMint(bob), 0, "maxMint is zero in a deficit");
        vm.prank(bob);
        vm.expectRevert(VifiUSDC.PriceUndefined.selector);
        vault.deposit(10e6, bob);
        metaVifi.markNav(int256(10e6)); // NAV back to the obligation: no deficit, zero equity
        assertEq(vault.maxDeposit(bob), type(uint256).max);
        _deposit(bob, 10e6);
    }

    /// @dev Lead "a deposit funds a waiting epoch only when a fee is pending": with every fee zero, a
    /// deposit still funds the struck epoch it brings float for.
    function test_deposit_fundsAWaitingEpochWithFeesOff() public {
        _deposit(alice, 100e6);
        _request(alice, 40e18);
        metaVifi.setDeliverableCap(0, true);
        _fulfilNext();
        (,,,, uint256 obligation, uint256 paid) = vault.epochAt(1);
        assertEq(paid, 0, "struck unfunded");
        metaVifi.setDeliverableCap(0, false);
        _deposit(bob, 10e6);
        (,,,,, paid) = vault.epochAt(1);
        assertEq(paid, obligation, "the deposit funded the waiting epoch");
    }

    /// @dev Audit finding 18: a strike in the block of an earlier touch still charges the
    /// performance fee on the gain its own mark books.
    function test_performanceFee_chargedOnASameBlockStrike() public {
        _deposit(alice, 1_000e6);
        vault.setFees(0, 0, 0, 2_000);
        _request(alice, 500e18);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        _deposit(bob, 1e6); // the touch: lastFeeAccrual is now this block
        metaVifi.setUnmarkedGain(100e6);
        vault.fulfillEpoch();
        assertApproxEqRel(metaVifi.purse() + vault.pendingManagerFees(), 20e6, 0.01e18, "20% of the gain");
    }

    /// @dev Lead "frequent deposits floor the management fee to zero": the sub-unit residue carries
    /// forward instead of being dropped on every touch.
    function test_managementFee_survivesTouchesEverySecond() public {
        _deposit(alice, 1_000e6);
        vault.setFees(0, 0, 200, 0);
        uint256 start = block.timestamp; // via_ir caches `block.timestamp`, so step from a local
        for (uint256 i = 0; i < 600; i++) {
            vm.warp(start + i + 1);
            _deposit(bob, 1e6);
        }
        // 2% a year on at least $1,000 for 600 s is at least 380 raw units.
        assertGe(metaVifi.purse() + vault.pendingManagerFees(), 380);
    }

    /// @dev Lead "the performance fee is charged on the management fee": the gain base is the share
    /// price after the management fee comes off, so no dollar is taxed twice (core-maths Remark 9).
    function test_performanceFee_netsTheManagementFee() public {
        _deposit(alice, 1_000e6);
        vault.setFees(0, 0, 200, 2_000);
        vm.warp(block.timestamp + 365 days);
        metaVifi.setUnmarkedGain(100e6);
        _deposit(bob, 1e6);
        // mgmt 2% of 1,100 = 22; perf 20% of (1,100 - 22 - 1,000) = 15.6; together 37.6.
        assertApproxEqAbs(metaVifi.purse() + vault.pendingManagerFees(), 37.6e6, 0.01e6);
    }
}

/// @notice The previews against the calls over a funded venue, on the mock core that lists one venue
contract VifiUSDCPreviewTest is VifiUSDCFixture {
    /// @dev What a deposit of `assets` mints and what a mint of `shares` costs, each from the same state
    function _calls(uint256 assets, uint256 shares) internal returns (uint256 minted, uint256 paid) {
        _fund(bob, 100_000_000e6);
        uint256 snap = vm.snapshotState();
        minted = _deposit(bob, assets);
        vm.revertToState(snap);
        vm.prank(bob);
        paid = vault.mint(shares, bob);
        vm.revertToState(snap);
    }

    /// @dev A funded venue's principal is already in the NAV, so it adds nothing to either preview:
    /// with 1,000 USDC in the vault and 500 of it in the venue, 100 USDC quotes 100 shares
    function test_previews_equalTheCallsWithAFundedVenue() public {
        _deposit(alice, 1_000e6);
        metaVifi.setVenueMarked(500e6);
        uint256 quotedShares = vault.previewDeposit(100e6);
        uint256 quotedAssets = vault.previewMint(100e18);
        assertEq(quotedShares, 100e18, "previewDeposit ignores the venue's principal");
        assertEq(quotedAssets, 100e6, "previewMint ignores the venue's principal");
        (uint256 minted, uint256 paid) = _calls(100e6, 100e18);
        assertEq(quotedShares, minted, "previewDeposit equals deposit");
        assertEq(quotedAssets, paid, "previewMint equals mint");
    }

    /// @dev Over a funded venue only the gain above the watermark is counted, and the call's mark books it
    function test_previews_countOnlyTheGainOverTheWatermark() public {
        _deposit(alice, 1_000e6);
        metaVifi.setVenueMarked(500e6);
        metaVifi.setUnmarkedGain(100e6);
        uint256 quotedShares = vault.previewDeposit(110e6);
        uint256 quotedAssets = vault.previewMint(100e18);
        assertApproxEqRel(quotedShares, 100e18, 1e9, "the 100 gain lifts the price to 1.10");
        assertApproxEqAbs(quotedAssets, 110e6, 1, "and the mint costs 110");
        (uint256 minted, uint256 paid) = _calls(110e6, 100e18);
        assertEq(quotedShares, minted, "previewDeposit equals deposit");
        assertEq(quotedAssets, paid, "previewMint equals mint");
    }

    /// @dev A gain already paid out of a venue is in no venue's value, so the preview reads it from the core,
    /// and the call's mark books it
    function test_previews_countAGainThatWasPaidOut() public {
        _deposit(alice, 1_000e6);
        metaVifi.setVenueMarked(500e6);
        metaVifi.setPendingGain(100e6);
        uint256 quotedShares = vault.previewDeposit(110e6);
        uint256 quotedAssets = vault.previewMint(100e18);
        assertApproxEqRel(quotedShares, 100e18, 1e9, "the 100 gain lifts the price to 1.10");
        assertApproxEqAbs(quotedAssets, 110e6, 1, "and the mint costs 110");
        (uint256 minted, uint256 paid) = _calls(110e6, 100e18);
        assertEq(quotedShares, minted, "previewDeposit equals deposit");
        assertEq(quotedAssets, paid, "previewMint equals mint");
    }

    /// @dev A venue delisted after it paid out a gain leaves that gain pending with no listed venue. The previews
    /// read it from the core, not from a venue, so they still count it
    function test_previews_countAPendingGainWhenNoVenueIsListed() public {
        _deposit(alice, 1_000e6);
        metaVifi.setVenueDelisted(true);
        metaVifi.setPendingGain(100e6);
        assertEq(metaVifi.adapterCount(), 0, "no venue is listed");
        uint256 quotedShares = vault.previewDeposit(110e6);
        uint256 quotedAssets = vault.previewMint(100e18);
        assertApproxEqRel(quotedShares, 100e18, 1e9, "the 100 gain lifts the price to 1.10");
        assertApproxEqAbs(quotedAssets, 110e6, 1, "and the mint costs 110");
        (uint256 minted, uint256 paid) = _calls(110e6, 100e18);
        assertEq(quotedShares, minted, "previewDeposit equals deposit");
        assertEq(quotedAssets, paid, "previewMint equals mint");
    }

    /// @dev Where the mark can book none of the pending gain, the previews stay on the side ERC-4626 allows
    function test_previews_stayOnTheSafeSideWhenTheMarkBooksNoneOfAPendingGain() public {
        _deposit(alice, 1_000e6);
        metaVifi.setPendingGain(100e6);
        metaVifi.setPendingGainBookable(0);
        uint256 quotedShares = vault.previewDeposit(110e6);
        uint256 quotedAssets = vault.previewMint(100e18);
        (uint256 minted, uint256 paid) = _calls(110e6, 100e18);
        assertLt(quotedShares, minted, "previewDeposit is under deposit");
        assertGt(quotedAssets, paid, "previewMint is over mint");
    }

    function test_fuzz_previews_equalTheCallsWithAVenueAndAGain(
        uint256 principal,
        uint256 gain,
        uint256 pending,
        uint256 assets,
        uint256 shares
    ) public {
        _deposit(alice, 100e6);
        metaVifi.setVenueMarked(bound(principal, 0, 1_000_000e6));
        metaVifi.setUnmarkedGain(bound(gain, 0, 1_000e6));
        metaVifi.setPendingGain(bound(pending, 0, 1_000e6));
        assets = bound(assets, 1e6, 1_000_000e6);
        shares = bound(shares, 1e18, 1_000_000e18);
        uint256 quotedShares = vault.previewDeposit(assets);
        uint256 quotedAssets = vault.previewMint(shares);
        (uint256 minted, uint256 paid) = _calls(assets, shares);
        assertEq(quotedShares, minted, "previewDeposit equals deposit");
        assertEq(quotedAssets, paid, "previewMint equals mint");
    }

    /// @dev Whatever part of the pending gain the mark books, the previews never promise more than the calls
    function test_fuzz_previews_boundTheCallsWhenTheMarkBooksPartOfAPendingGain(
        uint256 pending,
        uint256 bookable,
        uint256 assets,
        uint256 shares
    ) public {
        _deposit(alice, 100e6);
        pending = bound(pending, 0, 1_000e6);
        metaVifi.setPendingGain(pending);
        metaVifi.setPendingGainBookable(bound(bookable, 0, pending));
        assets = bound(assets, 1e6, 1_000_000e6);
        shares = bound(shares, 1e18, 1_000_000e18);
        uint256 quotedShares = vault.previewDeposit(assets);
        uint256 quotedAssets = vault.previewMint(shares);
        (uint256 minted, uint256 paid) = _calls(assets, shares);
        assertLe(quotedShares, minted, "previewDeposit <= deposit");
        assertGe(quotedAssets, paid, "previewMint >= mint");
    }
}
