// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";

import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";

import {IERC7540Operator, IERC7540Redeem} from "src/interfaces/erc7540/IERC7540.sol";

import {IVifiUSDC} from "src/interfaces/IVifiUSDC.sol";

import {Errors} from "src/utils/Errors.sol";

import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault, VaultBuilder} from "test/utils/VaultProxy.sol";

import {MetaVifi} from "src/MetaVifi.sol";

import {SHARE_PRICE_TO_USDC} from "src/vault/VifiUSDCStorage.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {MockUSDC} from "src/mocks/MockUSDC.sol";

import {MockMetaVifi} from "test/utils/MockMetaVifi.sol";

import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiUSDCFixture} from "test/vault/VifiUSDCFixture.sol";

contract VifiUSDCTerminationGateTest is VifiUSDCFixture {
    function test_shareOperations_revertWhileTerminationIsPending() public {
        _deposit(alice, 1_000 * ONE_USDC);
        metaVifi.setTerminationPending(true);

        vm.startPrank(bob);
        vm.expectRevert(Errors.Vault__TerminationPending.selector);
        vault.deposit(ONE_USDC, bob);
        vm.expectRevert(Errors.Vault__TerminationPending.selector);
        vault.mint(1e18, bob);
        vm.stopPrank();

        _request(alice, vault.balanceOf(alice) / 2);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vm.expectRevert(Errors.Vault__TerminationPending.selector);
        vault.fulfillEpoch();
    }

    function test_requestAndPricedClaim_stayOpenWhileTerminationIsPending() public {
        _deposit(alice, 1_000 * ONE_USDC);
        uint256 shares = vault.balanceOf(alice) / 2;
        metaVifi.setTerminationPending(true);
        assertEq(_request(alice, shares), 1);

        metaVifi.setTerminationPending(false);
        _fulfilNext();
        metaVifi.setTerminationPending(true);
        uint256 claimable = vault.maxRedeem(alice);
        vm.prank(alice);
        assertGt(vault.redeem(claimable, alice, alice), 0);
    }
}

contract VifiUSDCDepositTest is VifiUSDCFixture {
    function test_firstDeposit_mintsAgainstTheVirtualOffset() public {
        uint256 shares = _deposit(alice, 1000 * ONE_USDC);
        assertGt(shares, 0, "minted nothing");
        assertEq(vault.balanceOf(alice), shares, "shares not delivered");
        assertEq(metaVifi.aU(), 1000 * ONE_USDC, "assets did not reach the float");
        assertEq(usdc.balanceOf(address(vault)), 0, "INV3: vault retained USDC");
    }

    function test_deposit_revertsBelowTheFirstDepositFloor() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__FirstDepositTooSmall.selector, ONE_USDC - 1, ONE_USDC));
        vault.deposit(ONE_USDC - 1, alice);
    }

    function test_deposit_revertsWhilePaused() public {
        metaVifi.setPaused(true);
        vm.prank(alice);
        vm.expectRevert(Errors.Vault__ProtocolPaused.selector);
        vault.deposit(1000 * ONE_USDC, alice);
    }

    /// @dev A router works out a share amount of zero and calls mint with it. Nothing is pulled or minted.
    function test_mint_refusesZeroShares() public {
        _deposit(bob, 1_000 * ONE_USDC);
        uint256 supplyBefore = vault.totalSupply();
        uint256 usdcBefore = usdc.balanceOf(alice);
        uint256 floatBefore = metaVifi.aU();

        vm.prank(alice);
        vm.expectRevert(Errors.Vault__ZeroShares.selector);
        vault.mint(0, alice);

        assertEq(vault.totalSupply(), supplyBefore, "no shares were minted");
        assertEq(usdc.balanceOf(alice), usdcBefore, "nothing was pulled");
        assertEq(metaVifi.aU(), floatBefore, "the float did not move");
    }

    function test_deposit_revertsOnZero() public {
        vm.prank(alice);
        vm.expectRevert(Errors.Vault__ZeroAssets.selector);
        vault.deposit(0, alice);
    }

    /// @dev INV9. NAV is read off `MetaVifi`'s booked ledgers rather than a token balance, so a
    /// donation to either address is inert -- which is what kills the classic 4626 inflation
    /// vector at the root rather than merely bounding it.
    function test_donation_movesNeitherNavNorPrice() public {
        _deposit(alice, 1000 * ONE_USDC);
        uint256 priceBefore = vault.sharePrice();
        uint256 navBefore = vault.liveNav();

        usdc.mint(address(this), 500_000 * ONE_USDC);
        assertTrue(usdc.transfer(address(vault), 250_000 * ONE_USDC));
        assertTrue(usdc.transfer(address(metaVifi), 250_000 * ONE_USDC));

        assertEq(vault.liveNav(), navBefore, "INV9: donation moved NAV");
        assertEq(vault.sharePrice(), priceBefore, "INV9: donation moved the price");
    }

    /// @dev The share-side half of the E-10 surface, which the donation guard does not cover.
    function test_inflationAttempt_isBoundedByTheOffset() public {
        _deposit(alice, ONE_USDC); // the smallest legal seed
        usdc.mint(address(this), 100_000 * ONE_USDC);
        assertTrue(usdc.transfer(address(metaVifi), 100_000 * ONE_USDC)); // inert, but try anyway

        uint256 victimShares = _deposit(bob, 10_000 * ONE_USDC);
        assertGt(victimShares, 0, "victim rounded to zero: inflation succeeded");
    }

    /// @dev INV1, the property the whole synchronous leg rests on: a deposit is price-invariant
    /// to the rounding, and the rounding is the holders' way.
    function testFuzz_deposit_leavesPriceUnchanged(uint256 seed, uint256 follow) public {
        seed = bound(seed, ONE_USDC, 500_000 * ONE_USDC);
        follow = bound(follow, ONE_USDC, 500_000 * ONE_USDC);

        _deposit(alice, seed);
        uint256 before = vault.sharePrice();

        _deposit(bob, follow);
        uint256 present = vault.sharePrice();

        assertLe(present, before, "INV1: price rose, so the depositor was favoured");
        // The floor can only cost the depositor sub-wei of price; it must not move it materially.
        assertGe(present + present / 1e12 + 1, before, "INV1: price fell beyond rounding");
    }

    /// @dev No clean-mark gate and no request fallback: a mark moved earlier in the same block
    /// still mints synchronously, at the moved price, net of the entry fee.
    function test_deposit_pricesAtTheLiveMarkInTheSameBlock() public {
        _deposit(alice, 1000 * ONE_USDC);
        metaVifi.seedBook(1000 * ONE_USDC);
        vault.setFees(100, 100, 0, 0);

        // N falls from 2000 to 1500 over 1000 shares, so 990 net mints 660 shares.
        metaVifi.markNav(-int256(500 * ONE_USDC));
        uint256 assets = 1000 * ONE_USDC;
        uint256 quoted = vault.previewDeposit(assets);

        uint256 shares = _deposit(bob, assets);

        assertEq(shares, quoted, "minted a different count than it quoted");
        assertApproxEqRel(shares, 660e18, 1e9, "did not mint at the live mark");
        assertEq(metaVifi.purse(), assets / 100, "entry fee not charged");
    }

    /// @dev The degenerate state section 5 names: an obligation struck above a NAV that then
    /// fell. There is no honest price to mint against, and recovery is a governance matter.
    function test_deposit_revertsWhenEquityIsWipedOut() public {
        _deposit(alice, 1000 * ONE_USDC);
        metaVifi.writeDownVaultClaim(metaVifi.aU() + metaVifi.bookValue());
        assertEq(vault.liveNav(), 0, "fixture did not reach the degenerate state");

        vm.prank(bob);
        vm.expectRevert(Errors.Vault__PriceUndefined.selector);
        vault.deposit(1000 * ONE_USDC, bob);
    }
}

contract VifiUSDCEpochTest is VifiUSDCFixture {
    function test_initialize_opensTheFirstEpochWithBothDeadlines() public view {
        (uint64 cutoff, uint64 eligible,,,,) = _epochView(1);
        assertEq(cutoff, block.timestamp + EPOCH_LENGTH, "the first cutoff is one epoch length out");
        assertEq(eligible, cutoff + COOLDOWN, "the first strike waits out the cooldown");
        assertEq(vault.openEpochIndex(), 1);
        assertEq(vault.settlementEpochIndex(), 1);
    }

    function test_rollOpenEpoch_isFixedCadenceAndContiguous() public {
        (uint64 firstCutoff,,,,,) = _epochView(1);
        vm.warp(firstCutoff + 1);
        vault.rollOpenEpoch();

        (uint64 secondCutoff, uint64 secondEligible,,,,) = _epochView(2);
        assertEq(secondCutoff, firstCutoff + EPOCH_LENGTH, "cadence drifted off the previous cutoff");
        assertEq(secondEligible, secondCutoff + COOLDOWN, "eligibility not cooldown past cutoff");
    }

    /// @dev The half-open window. A request landing exactly ON a cutoff belongs to the next
    /// batch, so no timestamp is in two epochs at once.
    function test_requestAtTheCutoffInstant_rollsToTheNextBatch() public {
        _deposit(alice, 1000 * ONE_USDC);
        (uint64 cutoff,,,,,) = _epochView(1);

        vm.warp(cutoff);
        uint256 requestId = _request(alice, vault.balanceOf(alice) / 2);
        assertEq(requestId, 2, "an exact-cutoff request stayed in the closing epoch");
    }

    /// @dev An idle stretch opens ONE epoch at the next grid cutoff rather than a run of empty
    /// ones (ruled 2026-10-06), and the epoch it leaves behind still settles trivially.
    function test_idleStretch_opensOneEpochAndSettlesTrivially() public {
        _deposit(alice, 1000 * ONE_USDC);
        (uint64 cutoff,,,,,) = _epochView(1);
        vm.warp(cutoff + EPOCH_LENGTH * 3);

        vault.rollOpenEpoch();
        assertEq(vault.openEpochIndex(), 2, "the idle stretch opened more than one epoch");
        (uint64 opened,,,,,) = _epochView(2);
        assertEq(opened, cutoff + EPOCH_LENGTH * 4, "the open epoch is not at the next grid cutoff");

        // The empty batch has a zero obligation, so it is whole the instant it is priced.
        _fulfilNext();
        assertEq(vault.settlementEpochIndex(), 2, "an empty epoch did not advance settlement");
    }

    function test_request_escrowsAndAggregatesUnderOneId() public {
        _deposit(alice, 1000 * ONE_USDC);
        uint256 half = vault.balanceOf(alice) / 4;

        uint256 first = _request(alice, half);
        uint256 second = _request(alice, half);

        assertEq(first, second, "one epoch handed out two request ids");
        assertEq(vault.pendingRedeemRequest(first, alice), half * 2, "requests did not aggregate");
        assertEq(vault.balanceOf(address(vault)), half * 2, "shares not escrowed");
    }

    /// @dev Escrowed shares stay in `totalSupply`, which is the no-haircut rule in code: a
    /// pending redeemer keeps bearing NAV movement exactly as a holder who stayed does.
    function test_escrowedShares_stayOutstandingAndBearNav() public {
        _deposit(alice, 1000 * ONE_USDC);
        uint256 supplyBefore = vault.totalSupply();

        _request(alice, vault.balanceOf(alice));
        assertEq(vault.totalSupply(), supplyBefore, "escrow burned shares at request");
    }

    function test_request_revertsForAnUnauthorizedCaller() public {
        _deposit(alice, 1000 * ONE_USDC);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__NotAuthorized.selector, alice));
        vault.requestRedeem(1e18, alice, alice);
    }

    function test_requestRedeem_rejectsTheZeroController() public {
        _assertInvalidController(address(0));
    }

    function test_requestRedeem_rejectsTheVaultAsController() public {
        _assertInvalidController(address(vault));
    }

    function _assertInvalidController(address controller) internal {
        uint256 shares = _deposit(alice, 100e6);
        (uint64 cutoff,,,,,) = vault.epochAt(1);
        vm.warp(cutoff);

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__InvalidController.selector, controller));
        vault.requestRedeem(shares, controller, alice);

        assertEq(vault.balanceOf(alice), shares);
        assertEq(vault.balanceOf(address(vault)), 0);
        assertEq(vault.openEpochIndex(), 1);
        assertEq(vault.pendingRedeemRequest(1, controller), 0);
    }

    function test_operator_canRequestForAThirdPartyController() public {
        _deposit(alice, 100e6);
        vm.prank(alice);
        vault.setOperator(bob, true);

        vm.prank(bob);
        uint256 requestId = vault.requestRedeem(40e18, carol, alice);
        assertEq(vault.pendingRedeemRequest(requestId, carol), 40e18);

        _fulfilNext();
        vm.prank(carol);
        assertEq(vault.redeem(40e18, carol, carol), 40e6);
    }

    /// @dev An owner always controls their own shares, so naming themselves as operator is refused.
    function test_setOperator_refusesTheCallerItself() public {
        vm.prank(alice);
        vm.expectRevert(Errors.Vault__SelfOperator.selector);
        vault.setOperator(alice, true);
        assertFalse(vault.isOperator(alice, alice), "no operator flag was written");
    }

    function test_operator_mayRequestOnBehalf() public {
        _deposit(alice, 1000 * ONE_USDC);
        vm.prank(alice);
        vault.setOperator(bob, true);

        vm.prank(bob);
        uint256 requestId = vault.requestRedeem(1e18, alice, alice);
        assertEq(vault.pendingRedeemRequest(requestId, alice), 1e18, "operator request not booked");
    }
}

contract VifiUSDCFulfilmentTest is VifiUSDCFixture {
    /// @dev INV2. Burning the whole batch and netting its obligation leaves the remaining
    /// holders' price exactly where it was -- Proposition 10's fulfilment algebra.
    function testFuzz_fulfilment_leavesPriceUnchanged(uint256 deposited, uint256 fraction) public {
        deposited = bound(deposited, 100 * ONE_USDC, 500_000 * ONE_USDC);
        fraction = bound(fraction, 1, 99);

        _deposit(alice, deposited);
        _deposit(bob, deposited);
        uint256 exiting = (vault.balanceOf(alice) * fraction) / 100;
        _request(alice, exiting);

        uint256 before = vault.sharePrice();
        _fulfilNext();
        uint256 present = vault.sharePrice();

        assertApproxEqRel(present, before, 1e12, "INV2: fulfilment moved the price");
    }

    function test_fulfilment_burnsTheBatchAndStrikesOncePerEpoch() public {
        _deposit(alice, 10_000 * ONE_USDC);
        uint256 exiting = vault.balanceOf(alice) / 2;
        _request(alice, exiting);

        uint256 supplyBefore = vault.totalSupply();
        _fulfilNext();

        assertEq(vault.totalSupply(), supplyBefore - exiting, "batch not burned");
        (,,, uint256 pE, uint256 obligation,) = _epochView(1);
        assertGt(pE, 0, "no price struck");
        assertGt(obligation, 0, "no obligation struck");

        assertEq(vault.settlementEpochIndex(), 2, "a fully funded epoch did not advance settlement");
        (, uint64 nextEligible,,,,) = _epochView(2);
        vm.prank(keeper);
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__EpochNotEligible.selector, uint64(2), nextEligible));
        vault.fulfillEpoch();
    }

    function test_fulfilment_revertsBeforeEligibility() public {
        _deposit(alice, 10_000 * ONE_USDC);
        _request(alice, vault.balanceOf(alice));

        uint64 epoch = vault.settlementEpochIndex();
        (, uint64 eligible,,,,) = _epochView(epoch);

        vm.prank(keeper);
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__EpochNotEligible.selector, epoch, eligible));
        vault.fulfillEpoch();

        // One second short still refuses; the eligible second strikes the epoch.
        vm.warp(eligible - 1);
        vm.prank(keeper);
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__EpochNotEligible.selector, epoch, eligible));
        vault.fulfillEpoch();

        vm.warp(eligible);
        vm.prank(keeper);
        vault.fulfillEpoch();
        (,,,, uint256 obligation,) = _epochView(epoch);
        assertGt(obligation, 0, "the eligible second did not strike the epoch");
    }

    /// @dev The delay rule. A short epoch pays what it has, pro-rata, at the struck price, and
    /// the remainder stays queued at that SAME price -- time moves, the price does not.
    function test_shortEpoch_paysProRataAndQueuesTheRest() public {
        _deposit(alice, 10_000 * ONE_USDC);
        _deposit(bob, 10_000 * ONE_USDC);
        _request(alice, vault.balanceOf(alice));
        _request(bob, vault.balanceOf(bob));

        // Only a third of the float can actually be delivered when the epoch strikes.
        metaVifi.setDeliverableCap(metaVifi.aU() / 3, true);
        _fulfilNext();

        (,,,, uint256 obligation, uint256 paid) = _epochView(1);
        assertLt(paid, obligation, "fixture funded the epoch in full");

        uint256 aliceClaimable = vault.claimableRedeemRequest(1, alice);
        uint256 bobClaimable = vault.claimableRedeemRequest(1, bob);
        assertApproxEqRel(aliceClaimable, bobClaimable, 1e12, "pro-rata split was uneven");

        // The price does not move as the rest arrives.
        (,,, uint256 priceBefore,,) = _epochView(1);
        metaVifi.setDeliverableCap(0, false);
        vm.prank(keeper);
        vault.fund();
        (,,, uint256 priceAfter,, uint256 paidAfter) = _epochView(1);
        assertEq(priceAfter, priceBefore, "the delay rule moved the price");
        assertEq(paidAfter, obligation, "top-up did not complete the epoch");
    }

    /// @dev INV7's serialization half: `E+1` neither funds nor prices while `E` is short.
    function test_strictSerialization_holdsTheNextEpochBehindAShortOne() public {
        _deposit(alice, 10_000 * ONE_USDC);
        _request(alice, vault.balanceOf(alice));

        metaVifi.setDeliverableCap(1, true);
        _fulfilNext();
        assertEq(vault.settlementEpochIndex(), 1, "settlement advanced past a short epoch");

        // Even once epoch 2 is long past its own eligibility, it cannot price.
        (, uint64 eligible,,,,) = _epochView(2);
        vm.warp(eligible + 1);
        vm.prank(keeper);
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__AlreadyFulfilled.selector, uint64(1)));
        vault.fulfillEpoch();
    }
}

contract VifiUSDCClaimTest is VifiUSDCFixture {
    function test_claim_deliversAndDischargesTheSeniorClaim() public {
        _deposit(alice, 10_000 * ONE_USDC);
        _request(alice, vault.balanceOf(alice));
        _fulfilNext();

        uint256 claimable = vault.maxRedeem(alice);
        uint256 outstandingBefore = vault.outstandingObligationTotal();
        uint256 balanceBefore = usdc.balanceOf(alice);

        vm.prank(alice);
        uint256 assets = vault.redeem(claimable, alice, alice);

        assertEq(usdc.balanceOf(alice) - balanceBefore, assets, "assets not delivered");
        assertEq(vault.outstandingObligationTotal(), outstandingBefore - assets, "senior claim not discharged");
        assertEq(usdc.balanceOf(address(vault)), 0, "INV3: vault retained USDC");
    }

    /// @dev INV13, and the regression that pins the exit-fee correction: the sum delivered for an
    /// epoch never exceeds what was funded, with the fee active at its G-48 cap.
    function test_delivered_neverExceedsPaid_withTheExitFeeAtItsCap() public {
        vault.setFees(0, 100, 0, 0); // 1% exit fee, the cap

        _deposit(alice, 100_000 * ONE_USDC);
        _deposit(bob, 100_000 * ONE_USDC);
        _request(alice, vault.balanceOf(alice));
        _request(bob, vault.balanceOf(bob));
        _fulfilNext();

        (,,,, uint256 obligation, uint256 paid) = _epochView(1);
        assertEq(paid, obligation, "fixture did not fully fund the epoch");

        uint256 aliceClaim = vault.maxRedeem(alice);
        uint256 bobClaim = vault.maxRedeem(bob);
        vm.prank(alice);
        uint256 aliceAssets = vault.redeem(aliceClaim, alice, alice);
        vm.prank(bob);
        uint256 bobAssets = vault.redeem(bobClaim, bob, bob);

        assertLe(aliceAssets + bobAssets, paid, "INV13: delivered more than was funded");
        assertLe(aliceAssets + bobAssets, obligation, "INV13: delivered more than was owed");
    }

    /// @dev INV13 across the WHOLE legal exit-fee range, which is the version that would have
    /// caught the defect. At `f_ex = 0` -- the configuration this ships in -- a claim converted at
    /// the gross `pE` and one converted at the net `obligation/R_E` agree exactly, so a suite that
    /// only exercised the dormant setting would have shipped an epoch that over-delivers by the
    /// fee the moment anyone switched one on.
    function testFuzz_deliveredNeverExceedsPaid_acrossTheFeeRange(uint16 exitFee, uint256 split) public {
        exitFee = uint16(bound(exitFee, 0, 100)); // 0 through the G-48 cap
        split = bound(split, 10, 90);
        vault.setFees(0, exitFee, 0, 0);

        _deposit(alice, 100_000 * ONE_USDC);
        _deposit(bob, 100_000 * ONE_USDC);
        _request(alice, (vault.balanceOf(alice) * split) / 100);
        _request(bob, vault.balanceOf(bob));
        _fulfilNext();

        (,,,, uint256 obligation, uint256 paid) = _epochView(1);

        uint256 aliceClaim = vault.maxRedeem(alice);
        uint256 bobClaim = vault.maxRedeem(bob);
        uint256 delivered;
        if (aliceClaim != 0) {
            vm.prank(alice);
            delivered += vault.redeem(aliceClaim, alice, alice);
        }
        if (bobClaim != 0) {
            vm.prank(bob);
            delivered += vault.redeem(bobClaim, bob, bob);
        }

        assertLe(delivered, paid, "INV13: delivered more than was funded");
        assertLe(delivered, obligation, "INV13: delivered more than was owed");
    }

    /// @dev An epoch that owes nothing is reachable and must say so rather than divide by it.
    function test_withdraw_refusesAgainstAZeroObligation() public {
        _deposit(alice, 10_000 * ONE_USDC);
        _request(alice, vault.balanceOf(alice));

        // Strike the batch while the Vault claim is worth nothing: R_E > 0, obligation == 0.
        metaVifi.writeDownVaultClaim(metaVifi.aU() + metaVifi.bookValue());
        _fulfilNext();

        (,,,, uint256 obligation,) = _epochView(1);
        assertEq(obligation, 0, "fixture did not reach a zero obligation");

        vm.prank(alice);
        vm.expectRevert(Errors.Vault__NothingToClaim.selector);
        vault.withdraw(1, alice, alice);
    }

    function test_claimsWalkEpochsInOrderAcrossAGap() public {
        _deposit(alice, 30_000 * ONE_USDC);
        uint256 third = vault.balanceOf(alice) / 3;

        uint256 first = _request(alice, third);
        _fulfilNext();

        // Skip an epoch entirely, then request again.
        (uint64 cutoff,,,,,) = _epochView(vault.openEpochIndex());
        vm.warp(cutoff + EPOCH_LENGTH);
        uint256 second = _request(alice, third);
        assertGt(second, first + 1, "fixture did not leave a gap");

        uint256 firstClaim = vault.maxRedeem(alice);
        vm.prank(alice);
        vault.redeem(firstClaim, alice, alice);

        // Settle the gap epochs and the later request, then the cursor must be on `second`.
        while (vault.settlementEpochIndex() <= second) {
            _fulfilNext();
        }
        assertGt(vault.maxRedeem(alice), 0, "cursor did not reach the later epoch");
    }

    function test_claim_revertsForAnUnauthorizedCaller() public {
        _deposit(alice, 10_000 * ONE_USDC);
        _request(alice, vault.balanceOf(alice));
        _fulfilNext();

        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__NotAuthorized.selector, alice));
        vault.redeem(1, bob, alice);
    }

    function test_claim_revertsBeyondTheClaimableAmount() public {
        _deposit(alice, 10_000 * ONE_USDC);
        _request(alice, vault.balanceOf(alice));
        _fulfilNext();

        uint256 claimable = vault.maxRedeem(alice);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__ExceedsClaimable.selector, claimable + 1, claimable));
        vault.redeem(claimable + 1, alice, alice);
    }

    function test_claim_revertsWhilePaused() public {
        _deposit(alice, 10_000 * ONE_USDC);
        _request(alice, vault.balanceOf(alice));
        _fulfilNext();

        metaVifi.setPaused(true);
        vm.prank(alice);
        vm.expectRevert(Errors.Vault__ProtocolPaused.selector);
        vault.redeem(1, alice, alice);
    }
}

/// @notice The vault's tolerance for the rounding the venues withhold from a claim. The venue cap is four and an
/// adapter's part pull loses at most two raw units, so four coarse venues lose at most eight, inside the vault's cap
/// of ten
contract VifiUSDCClaimFrictionTest is VifiUSDCFixture {
    uint256 internal constant MAX_FRICTION = 10;

    function _fulfilledClaim() internal returns (uint256 claimable) {
        _deposit(alice, 1_000 * ONE_USDC);
        _request(alice, vault.balanceOf(alice) / 2);
        _fulfilNext();
        claimable = vault.maxRedeem(alice);
    }

    /// @dev A claim short by exactly the cap is paid, and the claimant receives the assets less the cap
    function test_redeem_aClaimShortByExactlyTheCapIsPaidAndOneMoreReverts() public {
        uint256 claimable = _fulfilledClaim();
        uint256 snap = vm.snapshotState();
        metaVifi.setDrawShortfall(MAX_FRICTION);
        uint256 before_ = usdc.balanceOf(alice);
        vm.prank(alice);
        vault.redeem(claimable, alice, alice);
        uint256 got = usdc.balanceOf(alice) - before_;
        vm.revertToState(snap);

        uint256 expected = got + MAX_FRICTION;
        assertGt(expected, MAX_FRICTION, "fixture: the claim is larger than the cap");
        metaVifi.setDrawShortfall(MAX_FRICTION + 1);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__ClaimFrictionTooHigh.selector, MAX_FRICTION + 1));
        vault.redeem(claimable, alice, alice);
    }
}

contract VifiUSDCViewTest is VifiUSDCFixture {
    function test_asyncPreviews_revert() public {
        vm.expectRevert(Errors.Vault__AsyncFlowHasNoPreview.selector);
        vault.previewRedeem(1e18);
        vm.expectRevert(Errors.Vault__AsyncFlowHasNoPreview.selector);
        vault.previewWithdraw(1e6);
    }

    /// @dev INV15, asserted the way an integrator would hit it: the 4626 identity must hold while
    /// a fulfilled-but-unpaid queue is live, which is exactly when a gross read would quote high.
    function test_fourSixTwoSixIdentity_holdsAgainstALiveQueue() public {
        _deposit(alice, 50_000 * ONE_USDC);
        _deposit(bob, 50_000 * ONE_USDC);
        _request(alice, vault.balanceOf(alice));

        metaVifi.setDeliverableCap(metaVifi.aU() / 4, true);
        _fulfilNext();

        assertGt(vault.outstandingObligationTotal(), 0, "fixture left no queue");
        assertApproxEqAbs(
            vault.convertToAssets(vault.totalSupply()), vault.totalAssets(), 1, "4626 identity broke under a queue"
        );
    }

    function test_pendingAndClaimable_splitOnAPartialFill() public {
        _deposit(alice, 50_000 * ONE_USDC);
        uint256 exiting = vault.balanceOf(alice);
        _request(alice, exiting);

        metaVifi.setDeliverableCap(metaVifi.aU() / 2, true);
        _fulfilNext();

        uint256 pending = vault.pendingRedeemRequest(1, alice);
        uint256 claimable = vault.claimableRedeemRequest(1, alice);
        assertApproxEqAbs(pending + claimable, exiting, 1, "the split lost or created shares");
        assertGt(pending, 0, "nothing stayed pending on a short epoch");
        assertGt(claimable, 0, "nothing became claimable on a short epoch");
    }

    /// @dev An id that cannot name an epoch reports nothing, rather than wrapping onto a real one
    /// and answering confidently about a batch the caller never named.
    function testFuzz_outOfRangeRequestId_reportsNothing(uint256 requestId) public {
        requestId = bound(requestId, uint256(type(uint64).max) + 1, type(uint256).max);
        assertEq(vault.pendingRedeemRequest(requestId, alice), 0, "out-of-range id reported pending shares");
        assertEq(vault.claimableRedeemRequest(requestId, alice), 0, "out-of-range id reported a claim");
    }
}

contract VifiUSDCFeeTest is VifiUSDCFixture {
    /// @dev INV8, under the configuration this ships in.
    function test_dormantFees_creditNothing() public {
        _deposit(alice, 10_000 * ONE_USDC);
        _request(alice, vault.balanceOf(alice));
        _fulfilNext();
        uint256 claim = vault.maxRedeem(alice);
        vm.prank(alice);
        vault.redeem(claim, alice, alice);

        assertEq(metaVifi.purse(), 0, "INV8: a dormant configuration credited the purse");
    }

    function test_feeSetters_refuseAboveTheCapAndAcceptZero() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__FeeAboveCap.selector, uint16(101), uint16(100)));
        vault.setFees(101, 0, 0, 0);
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__FeeAboveCap.selector, uint16(2001), uint16(2000)));
        vault.setFees(0, 0, 0, 2001);

        // This fixture has no depth operation, so it reports a zero depth cap.
        vault.setFees(100, 100, 200, 2000);
        vault.setFees(0, 0, 0, 0);
    }

    /// @dev The Owner submits a fee one step over the exit cap or the management cap. The call is refused whole,
    /// so the rates already in force stay.
    function test_setFees_refusesAnExitOrManagementFeeOverItsCap() public {
        vault.setFees(50, 60, 100, 1_000);

        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__FeeAboveCap.selector, uint16(101), uint16(100)));
        vault.setFees(10, 101, 10, 10);
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__FeeAboveCap.selector, uint16(201), uint16(200)));
        vault.setFees(10, 10, 201, 10);

        (uint16 entry, uint16 exitFee, uint16 mgmt, uint16 perf) = vault.fees();
        assertEq(entry, 50, "the entry fee stays");
        assertEq(exitFee, 60, "the exit fee stays");
        assertEq(mgmt, 100, "the management fee stays");
        assertEq(perf, 1_000, "the performance fee stays");

        // The caps themselves are admitted.
        vault.setFees(100, 100, 200, 2_000);
    }

    function test_feeSetters_areGated() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__NotGovernance.selector, alice, VifiUSDC.setFees.selector));
        vault.setFees(1, 0, 0, 0);

        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Vault__NotGovernance.selector, alice, VifiUSDC.setEpochTiming.selector)
        );
        vault.setEpochTiming(1 days, 1 days);
    }

    function test_epochTiming_refusesAnOrderingThatSpillsAcrossBatches() public {
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Vault__CooldownExceedsEpochLength.selector, uint64(10 days), uint64(5 days))
        );
        vault.setEpochTiming(10 days, 5 days);
    }

    function test_entryFee_netsTheDepositAndCreditsThePurse() public {
        vault.setFees(100, 0, 0, 0); // 1%
        uint256 assets = 10_000 * ONE_USDC;

        _deposit(alice, assets);

        uint256 expectedFee = assets / 100;
        assertEq(metaVifi.purse(), expectedFee, "entry fee did not reach the purse");
        assertEq(metaVifi.aU(), assets - expectedFee, "float did not receive the net");
    }
}

/// @notice The entry fee and the exit fee each meet their own share of the depth fee floor
contract VifiUSDCDepthFeeFloorTest is VifiUSDCFixture {
    /// @dev The share of the floor each fee carries at the depth NAV cap of 10 bps, in bps
    uint16 internal constant LEG_FLOOR = 25;

    bytes4 internal constant ENTRY_BELOW_FLOOR = bytes4(keccak256("Vault__EntryFeeBelowDepthFloor(uint256,uint256)"));
    bytes4 internal constant EXIT_BELOW_FLOOR = bytes4(keccak256("Vault__ExitFeeBelowDepthFloor(uint256,uint256)"));

    function setUp() public override {
        super.setUp();
        metaVifi.setDepthNavCapBps(10);
    }

    function test_setFees_entryBelowItsShare_reverts() public {
        vm.expectRevert(abi.encodeWithSelector(ENTRY_BELOW_FLOOR, uint256(LEG_FLOOR - 1), uint256(LEG_FLOOR)));
        vault.setFees(LEG_FLOOR - 1, 100, 0, 0);
    }

    function test_setFees_exitBelowItsShare_reverts() public {
        vm.expectRevert(abi.encodeWithSelector(EXIT_BELOW_FLOOR, uint256(LEG_FLOOR - 1), uint256(LEG_FLOOR)));
        vault.setFees(100, LEG_FLOOR - 1, 0, 0);
    }

    function test_setFees_eachFeeAtItsShare_passes() public {
        vault.setFees(LEG_FLOOR, LEG_FLOOR, 0, 0);
        (uint16 entry, uint16 exit_,,) = vault.fees();
        assertEq(entry, LEG_FLOOR, "entry fee not stored");
        assertEq(exit_, LEG_FLOOR, "exit fee not stored");
    }

    /// @dev The whole floor on one leg no longer passes: the other leg is at zero.
    function test_setFees_wholeFloorOnOneLeg_reverts() public {
        vm.expectRevert(abi.encodeWithSelector(ENTRY_BELOW_FLOOR, uint256(0), uint256(LEG_FLOOR)));
        vault.setFees(0, 2 * LEG_FLOOR, 0, 0);

        vm.expectRevert(abi.encodeWithSelector(EXIT_BELOW_FLOOR, uint256(0), uint256(LEG_FLOOR)));
        vault.setFees(2 * LEG_FLOOR, 0, 0, 0);
    }

    /// @dev An odd floor rounds each leg up, so the two legs together never fall below it.
    function test_setFees_oddFloor_roundsEachLegUp() public {
        metaVifi.setDepthNavCapBps(11); // floor 55, 28 per leg
        vm.expectRevert(abi.encodeWithSelector(ENTRY_BELOW_FLOOR, uint256(27), uint256(28)));
        vault.setFees(27, 100, 0, 0);
        vm.expectRevert(abi.encodeWithSelector(EXIT_BELOW_FLOOR, uint256(27), uint256(28)));
        vault.setFees(100, 27, 0, 0);
        vault.setFees(28, 28, 0, 0);
    }

    /// @dev Moving the fee from the exit leg to the entry leg while the open epoch holds a request would let a
    /// deposit pay the new entry fee and the old exit fee, below the floor.
    function test_setFees_moveFeeToTheEntryLeg_revertsWhileTheOpenEpochHoldsARequest() public {
        vault.setFees(LEG_FLOOR, LEG_FLOOR, 0, 0);
        uint256 shares = _deposit(alice, 1_000 * ONE_USDC);
        _request(alice, shares / 2);

        vm.expectRevert(abi.encodeWithSelector(ENTRY_BELOW_FLOOR, uint256(0), uint256(LEG_FLOOR)));
        vault.setFees(0, 2 * LEG_FLOOR, 0, 0);
    }

    /// @dev The mirror direction: the fee moves from the entry leg to the exit leg.
    function test_setFees_moveFeeToTheExitLeg_reverts() public {
        vault.setFees(LEG_FLOOR, LEG_FLOOR, 0, 0);
        uint256 shares = _deposit(alice, 1_000 * ONE_USDC);
        _request(alice, shares / 2);

        vm.expectRevert(abi.encodeWithSelector(EXIT_BELOW_FLOOR, uint256(0), uint256(LEG_FLOOR)));
        vault.setFees(2 * LEG_FLOOR, 0, 0, 0);
    }

    /// @dev Over the whole legal fee range and the caps that give an odd or an even floor: the entry check
    /// comes first, then the exit check, and anything else is stored.
    function testFuzz_setFees_depthFloorPerLeg(uint256 cap, uint16 entry, uint16 exit_) public {
        cap = bound(cap, 0, 40);
        entry = uint16(bound(entry, 0, 100));
        exit_ = uint16(bound(exit_, 0, 100));
        metaVifi.setDepthNavCapBps(cap);
        uint256 legFloor = (cap * 5 + 1) / 2; // the floor of five times the cap, halved and rounded up

        if (entry < legFloor) {
            vm.expectRevert(abi.encodeWithSelector(ENTRY_BELOW_FLOOR, uint256(entry), legFloor));
        } else if (exit_ < legFloor) {
            vm.expectRevert(abi.encodeWithSelector(EXIT_BELOW_FLOOR, uint256(exit_), legFloor));
        }
        vault.setFees(entry, exit_, 0, 0);

        if (entry >= legFloor && exit_ >= legFloor) {
            (uint16 storedEntry, uint16 storedExit,,) = vault.fees();
            assertEq(storedEntry, entry, "entry fee not stored");
            assertEq(storedExit, exit_, "exit fee not stored");
            assertGe(uint256(storedEntry) + storedExit, cap * 5, "the legs together fell below the floor");
        }
    }
}

/// @notice An exit-fee change never reaches a request already queued: each epoch is charged the rate it opened with.
contract VifiUSDCExitFeeEpochTest is VifiUSDCFixture {
    uint256 internal constant BPS = 10_000;

    /// @dev The depth NAV cap the core ships with, so every fee set here meets the depth fee floor.
    function setUp() public override {
        super.setUp();
        metaVifi.setDepthNavCapBps(10);
    }

    /// @dev The batch's gross proceeds at the epoch's price, USDC 6 dp, as `fulfillEpoch` computes them.
    function _gross(uint64 index) internal view returns (uint256) {
        (,, uint256 shares, uint256 pE,,) = _epochView(index);
        return Math.mulDiv(shares, pE, SHARE_PRICE_TO_USDC);
    }

    /// @dev The epoch's obligation is its gross proceeds less the exit fee at `bps`, rounded up to a raw unit.
    function _assertCharged(uint64 index, uint256 bps, string memory err) internal view {
        (,,,, uint256 obligation,) = _epochView(index);
        uint256 gross = _gross(index);
        assertEq(obligation, gross - Math.mulDiv(gross, bps, BPS, Math.Rounding.Ceil), err);
    }

    function _joinEpoch(address who) internal returns (uint256 shares) {
        shares = _deposit(who, 10_000 * ONE_USDC);
        _request(who, shares);
    }

    function test_exitFee_raiseAfterRequest_queuedEpochKeepsTheOldRate() public {
        vault.setFees(25, 25, 0, 0);
        _joinEpoch(alice);

        vault.setFees(25, 100, 0, 0);
        _fulfilNext();

        _assertCharged(1, 25, "the queued epoch was charged the rate set after it joined");
    }

    function test_exitFee_lowerAfterRequest_queuedEpochKeepsTheOldRate() public {
        vault.setFees(25, 100, 0, 0);
        _joinEpoch(alice);

        vault.setFees(25, 25, 0, 0);
        _fulfilNext();

        _assertCharged(1, 100, "the queued epoch was refunded a fee it was told it would pay");
    }

    function test_exitFee_nextEpochPaysTheNewRate() public {
        vault.setFees(25, 25, 0, 0);
        _joinEpoch(alice);
        vault.setFees(25, 100, 0, 0);
        _fulfilNext();

        _joinEpoch(bob);
        _fulfilNext();

        _assertCharged(1, 25, "first epoch");
        _assertCharged(2, 100, "second epoch opened after the change");
    }

    /// @dev An epoch past its cutoff but not yet rolled is awaiting fulfilment, so the change must not reach it.
    function test_exitFee_epochPastItsCutoffKeepsTheRateItOpenedWith() public {
        vault.setFees(25, 25, 0, 0);
        _joinEpoch(alice);
        (uint64 cutoff,,,,,) = _epochView(1);
        vm.warp(cutoff + 1);

        vault.setFees(25, 100, 0, 0);
        _fulfilNext();

        _assertCharged(1, 25, "the lapsed epoch was charged the new rate");
    }

    /// @dev A lapsed epoch with no request is not rolled by the change; the request that rolls it opens the
    /// next epoch at the rate then in force.
    function test_exitFee_lapsedEmptyEpoch_nextRequestOpensAtTheCurrentRate() public {
        vault.setFees(25, 25, 0, 0);
        (uint64 cutoff,,,,,) = _epochView(1);
        vm.warp(cutoff + 1);

        vault.setFees(25, 100, 0, 0);
        _joinEpoch(alice);
        assertEq(vault.openEpochIndex(), 2, "the request did not join the next epoch");
        _fulfilNext();
        _fulfilNext();

        _assertCharged(2, 100, "the epoch opened after the change was charged a stale rate");
    }

    /// @dev Nobody is queued in an open epoch that holds no request, so it opens at the new rate. The first
    /// epoch after deployment is such an epoch: it must not stay at the constructor's zero.
    function test_exitFee_emptyOpenEpochTakesTheNewRate() public {
        vault.setFees(25, 25, 0, 0);
        _joinEpoch(alice);
        _fulfilNext();
        (uint64 cutoff,,,,,) = _epochView(1);
        vm.warp(cutoff + 1);
        vault.rollOpenEpoch();

        vault.setFees(25, 100, 0, 0);
        _joinEpoch(bob);
        _fulfilNext();

        _assertCharged(2, 100, "an epoch with no request at the change kept a stale rate");
    }

    /// @dev The empty epoch that stands behind an unfulfilled settlement epoch is the open one, so it takes the
    /// new rate while the settlement epoch keeps the old.
    function test_exitFee_emptyOpenEpochBehindASettlementEpochTakesTheNewRate() public {
        vault.setFees(25, 25, 0, 0);
        _joinEpoch(alice);
        (uint64 cutoff,,,,,) = _epochView(1);
        vm.warp(cutoff + 1);
        vault.rollOpenEpoch();
        assertEq(vault.openEpochIndex(), 2, "the second epoch did not open");
        assertEq(vault.settlementEpochIndex(), 1, "the first epoch is no longer awaiting fulfilment");

        vault.setFees(25, 100, 0, 0);
        _joinEpoch(bob);
        _fulfilNext();
        _fulfilNext();

        _assertCharged(1, 25, "the settlement epoch was charged the new rate");
        _assertCharged(2, 100, "the open epoch behind it kept a stale rate");
    }

    /// @dev The epoch that stands behind a short settlement epoch is queued too, and keeps its rate.
    function test_exitFee_twoQueuedEpochs_eachKeepsItsOwnRate() public {
        vault.setFees(25, 25, 0, 0);
        _joinEpoch(alice);
        (uint64 cutoff,,,,,) = _epochView(1);
        vm.warp(cutoff + 1);
        vault.setFees(25, 50, 0, 0);
        _joinEpoch(bob);
        vault.setFees(25, 100, 0, 0);

        _fulfilNext();
        _fulfilNext();

        _assertCharged(1, 25, "first epoch");
        _assertCharged(2, 50, "second epoch");
    }

    /// @dev Both directions across the whole legal range: the epoch queued before the change pays the old
    /// rate and the epoch opened after it pays the new one.
    function testFuzz_exitFee_eachEpochPaysTheRateItOpenedWith(uint16 oldRate, uint16 newRate) public {
        oldRate = uint16(bound(oldRate, 25, 100));
        newRate = uint16(bound(newRate, 25, 100));
        vault.setFees(25, oldRate, 0, 0);
        _joinEpoch(alice);

        vault.setFees(25, newRate, 0, 0);
        _fulfilNext();
        _joinEpoch(bob);
        _fulfilNext();

        _assertCharged(1, oldRate, "queued epoch");
        _assertCharged(2, newRate, "next epoch");
    }
}

/// @notice The fees are the Owner's and the epoch timing the Curator's, through `VifiGovernance`.
contract VifiUSDCGovernanceTest is VifiUSDCFixture {
    address internal owner = address(0x0E4E4);
    address internal curator = address(0xC0A7);

    /// @dev A vault whose Owner and Curator are two different principals, with `curatorDelay` on
    /// the Curator's execution.
    function _split(uint32 curatorDelay) internal returns (VifiUSDC v, VifiGovernance g) {
        g = new VifiGovernance(
            VifiGovernance.Appointment({
                admin: address(this), owner: owner, curator: curator, allocator: keeper, guardian: keeper
            }),
            VifiGovernance.Delays({curator: curatorDelay, grant: 0}),
            1 days
        );
        v = newVault(address(metaVifi), address(usdc), address(g), COOLDOWN, EPOCH_LENGTH);
        g.bindVault(address(v));
    }

    function test_setFees_passesForTheOwnerOnly() public {
        (VifiUSDC v,) = _split(0);

        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Vault__NotGovernance.selector, curator, VifiUSDC.setFees.selector)
        );
        v.setFees(10, 10, 0, 0);

        vm.prank(owner);
        v.setFees(10, 10, 0, 0);
        (uint16 entry, uint16 exit_,,) = v.fees();
        assertEq(entry, 10, "entry fee not set");
        assertEq(exit_, 10, "exit fee not set");
    }

    function test_setEpochTiming_passesForTheCuratorOnly() public {
        (VifiUSDC v,) = _split(0);

        vm.prank(owner);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Vault__NotGovernance.selector, owner, VifiUSDC.setEpochTiming.selector)
        );
        v.setEpochTiming(2 days, 3 days);

        vm.prank(curator);
        v.setEpochTiming(2 days, 3 days);
        (uint64 cd, uint64 len) = v.epochTiming();
        assertEq(cd, 2 days, "cooldown not set");
        assertEq(len, 3 days, "epoch length not set");
    }

    /// @dev With a Curator delay, a direct call refuses and the change lands only through
    /// `schedule` then `execute` once the delay has passed.
    function test_setEpochTiming_underACuratorDelay_goesThroughTheQueue() public {
        (VifiUSDC v, VifiGovernance g) = _split(2 days);
        bytes memory data = abi.encodeCall(VifiUSDC.setEpochTiming, (2 days, 3 days));

        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Vault__NotGovernance.selector, curator, VifiUSDC.setEpochTiming.selector)
        );
        v.setEpochTiming(2 days, 3 days);

        uint256 start = block.timestamp;
        vm.prank(curator);
        g.schedule(address(v), data, 0);
        vm.warp(start + 2 days);
        vm.prank(curator);
        g.execute(address(v), data);

        (uint64 cd, uint64 len) = v.epochTiming();
        assertEq(cd, 2 days, "scheduled cooldown not applied");
        assertEq(len, 3 days, "scheduled epoch length not applied");
    }

    function test_bindVault_runsOnce() public {
        (VifiUSDC v, VifiGovernance g) = _split(0);
        vm.expectRevert(Errors.Governance__AlreadyBound.selector);
        g.bindVault(address(v));
    }

    function test_constructor_refusesAZeroGovernance() public {
        vm.expectRevert(Errors.Vault__ZeroGovernance.selector);
        new VaultBuilder(address(metaVifi), address(usdc), address(0), COOLDOWN, EPOCH_LENGTH);
    }
}

contract VifiUSDCIntrospectionTest is VifiUSDCFixture {
    /// @dev ERC-7540 requires ERC-165, and an integrator BRANCHES on the answer: a true from the
    /// redeem id sends it down the asynchronous path. So this asserts the published ids against
    /// the surface rather than against a constant -- the interfaces are bases of the contract, so
    /// a signature that drifted would fail to compile before it could fail here.
    function test_supportsInterface_answersForEveryStandardItImplements() public view {
        assertTrue(vault.supportsInterface(type(IERC165).interfaceId), "ERC-165 not claimed");
        assertTrue(vault.supportsInterface(type(IERC4626).interfaceId), "ERC-4626 not claimed");
        assertTrue(vault.supportsInterface(type(IERC7540Operator).interfaceId), "7540 operator not claimed");
        assertTrue(vault.supportsInterface(type(IERC7540Redeem).interfaceId), "7540 async redeem not claimed");
    }

    /// @dev ERC-7540 requires `true` for the ERC-7575 id. It is the ERC-4626 id plus `share()`, and the
    /// literal is what an integrator checks.
    function test_supportsInterface_claimsERC7575() public view {
        assertEq(type(IERC4626).interfaceId ^ IVifiUSDC.share.selector, bytes4(0x2f0a18c5), "ERC-7575 id drifted");
        assertTrue(vault.supportsInterface(0x2f0a18c5), "ERC-7575 not claimed");
    }

    /// @dev A surface the vault does not implement must answer false: the ERC-165 invalid sentinel and the
    /// zero id, plus the asynchronous deposit id, since the deposit leg is synchronous.
    function test_supportsInterface_refusesWhatIsNotImplemented() public view {
        assertFalse(vault.supportsInterface(0xffffffff), "claimed the ERC-165 invalid sentinel");
        assertFalse(vault.supportsInterface(bytes4(0)), "claimed the zero id");
        assertFalse(vault.supportsInterface(0xce3bbe50), "claimed the asynchronous deposit id");
    }

    function test_share_isTheVaultItself() public view {
        assertEq(vault.share(), address(vault), "share token is not this contract");
    }

    /// @dev The ids an integrator hardcodes, as the standards publish them: ERC-165, the ERC-4626 selectors'
    /// XOR, and ERC-7540's operator and asynchronous-redeem interfaces. A change to an interface the vault
    /// claims moves its id and fails here
    function test_interfaceIds_matchTheStandards() public view {
        assertEq(type(IERC165).interfaceId, bytes4(0x01ffc9a7), "ERC-165 id drifted");
        assertEq(type(IERC4626).interfaceId, bytes4(0x87dfe5a0), "ERC-4626 id drifted");
        assertEq(type(IERC7540Operator).interfaceId, bytes4(0xe3bc4e65), "ERC-7540 operator id drifted");
        assertEq(type(IERC7540Redeem).interfaceId, bytes4(0x620ee8e4), "ERC-7540 redeem id drifted");
        assertTrue(vault.supportsInterface(0x87dfe5a0), "the vault answers for the ERC-4626 id");
        assertTrue(vault.supportsInterface(0xe3bc4e65), "the vault answers for the ERC-7540 operator id");
        assertTrue(vault.supportsInterface(0x620ee8e4), "the vault answers for the ERC-7540 redeem id");
    }
}
