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
        assertEq(metaVifi.purse(), spent / 100);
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

    function test_setFees_beforeFirstDepositDoesNotChargePrincipal() public {
        vault.setFees(0, 0, 0, 2_000);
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

    function test_loss_suspendsClaimsAndReservesUntilBackingReturns() public {
        _deposit(alice, 100e6);
        _deposit(bob, 100e6);
        _request(alice, 100e18);
        _request(bob, 50e18);
        _fulfilNext();
        vm.prank(alice);
        vault.redeem(25e18, alice, alice);
        uint256 obligation = vault.outstandingObligationTotal();
        metaVifi.seedBook(100e6);
        metaVifi.setUnbookedLoss(60e6);
        assertEq(vault.maxRedeem(alice), 0, "unbooked loss also suspends claims");
        metaVifi.markLoss();
        assertGt(metaVifi.aResU(), metaVifi.aU());
        assertEq(vault.maxRedeem(alice), 0);
        assertEq(vault.maxRedeem(bob), 0);
        assertEq(metaVifi.deployableFloat(), 0);
        assertEq(vault.fund(), 0);
        assertEq(vault.outstandingObligationTotal(), obligation);
        _deposit(carol, 60e6);
        assertGt(vault.maxRedeem(alice), 0);
        assertGt(vault.maxRedeem(bob), 0);
        _redeemMax(alice);
        _redeemMax(bob);
        assertEq(vault.outstandingObligationTotal(), 0);
        assertEq(metaVifi.aResU(), 0);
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
        metaVifi.setUnbookedLoss(250e6);
        metaVifi.markLoss();
        assertEq(vault.claimableRedeemRequest(1, alice), 0);
        assertEq(vault.claimableRedeemRequest(second, alice), 0);
        _deposit(bob, 250e6);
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

    function test_rollOpenEpoch_longBacklogHasBoundedProgress() public {
        (uint64 cutoff,,,,,) = vault.epochAt(1);
        vm.warp(cutoff + 100 * EPOCH_LENGTH);
        assertEq(vault.maxDeposit(alice), 0);
        vm.expectRevert(Errors.Vault__EpochBacklog.selector);
        _deposit(alice, 1e6);
        assertEq(vault.openEpochIndex(), 1, "failed deposit leaves no expired request window");
        assertEq(vault.rollOpenEpoch(), 33);
        assertEq(vault.rollOpenEpoch(), 65);
        assertEq(vault.rollOpenEpoch(), 97);
        assertEq(vault.rollOpenEpoch(), 102);
        uint256 id = _requestAfterDeposit();
        assertEq(id, 102);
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
}
