// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test, console} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {IERC7540Operator, IERC7540Redeem} from "src/interfaces/erc7540/IERC7540.sol";
import {VifiUSDC, IMetaVifiFloat} from "src/VifiUSDC.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiUSDCStorage} from "src/VifiUSDCStorage.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {MockMetaVifi} from "test/utils/MockMetaVifi.sol";

/// @notice The shared rig: a core, an asset, a vault bound to both, and funded actors.
abstract contract VifiUSDCFixture is Test {
    MockUSDC internal usdc;
    MockMetaVifi internal metaVifi;
    VifiUSDC internal vault;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);
    address internal carol = address(0xCA401);
    address internal keeper = address(0x4EE9E4);

    uint64 internal constant COOLDOWN = 7 days;
    uint64 internal constant EPOCH_LENGTH = 14 days;
    uint256 internal constant ONE_USDC = 1e6;

    function setUp() public virtual {
        usdc = new MockUSDC();
        metaVifi = new MockMetaVifi(IERC20(address(usdc)));
        vault = new VifiUSDC(address(metaVifi), address(usdc), COOLDOWN, EPOCH_LENGTH);

        _fund(alice, 1_000_000 * ONE_USDC);
        _fund(bob, 1_000_000 * ONE_USDC);
        _fund(carol, 1_000_000 * ONE_USDC);
    }

    function _fund(address who, uint256 amount) internal {
        usdc.mint(who, amount);
        vm.prank(who);
        usdc.approve(address(vault), type(uint256).max);
    }

    function _deposit(address who, uint256 assets) internal returns (uint256 shares) {
        vm.prank(who);
        return vault.deposit(assets, who);
    }

    function _request(address who, uint256 shares) internal returns (uint256 requestId) {
        vm.prank(who);
        return vault.requestRedeem(shares, who, who);
    }

    /// @dev Walk the clock to the settlement epoch's fulfilment moment and strike it.
    function _fulfilNext() internal {
        (, uint64 eligible,,,,) = _epochView(vault.settlementEpochIndex());
        if (block.timestamp < eligible) vm.warp(eligible);
        vm.prank(keeper);
        vault.fulfillEpoch();
    }

    function _epochView(uint64 index)
        internal
        view
        returns (uint64 cutoff, uint64 eligible, uint256 shares, uint256 pE, uint256 obligation, uint256 paid)
    {
        return vault.epochAt(index);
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
        vm.expectRevert();
        vault.deposit(ONE_USDC - 1, alice);
    }

    function test_deposit_revertsWhilePaused() public {
        metaVifi.setPaused(true);
        vm.prank(alice);
        vm.expectRevert(VifiUSDC.ProtocolPaused.selector);
        vault.deposit(1000 * ONE_USDC, alice);
    }

    function test_deposit_revertsOnZero() public {
        vm.prank(alice);
        vm.expectRevert(VifiUSDC.ZeroAssets.selector);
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

    /// @dev The degenerate state section 5 names: an obligation struck above a NAV that then
    /// fell. There is no honest price to mint against, and recovery is a governance matter.
    function test_deposit_revertsWhenEquityIsWipedOut() public {
        _deposit(alice, 1000 * ONE_USDC);
        metaVifi.writeDownVaultClaim(metaVifi.aU() + metaVifi.bookValue());
        assertEq(vault.liveNav(), 0, "fixture did not reach the degenerate state");

        vm.prank(bob);
        vm.expectRevert(VifiUSDC.PriceUndefined.selector);
        vault.deposit(1000 * ONE_USDC, bob);
    }
}

contract VifiUSDCEpochTest is VifiUSDCFixture {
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

    function test_idleStretch_producesEmptyEpochsThatSettleTrivially() public {
        _deposit(alice, 1000 * ONE_USDC);
        (uint64 cutoff,,,,,) = _epochView(1);
        vm.warp(cutoff + EPOCH_LENGTH * 3);

        vault.rollOpenEpoch();
        assertEq(vault.openEpochIndex(), 5, "cursor did not walk the idle stretch");

        // Each empty batch has a zero obligation, so it is whole the instant it is priced.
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
        vm.expectRevert(abi.encodeWithSelector(VifiUSDC.NotAuthorized.selector, alice));
        vault.requestRedeem(1e18, alice, alice);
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
        vm.expectRevert(abi.encodeWithSelector(VifiUSDC.EpochNotEligible.selector, uint64(2), nextEligible));
        vault.fulfillEpoch();
    }

    function test_fulfilment_revertsBeforeEligibility() public {
        _deposit(alice, 10_000 * ONE_USDC);
        _request(alice, vault.balanceOf(alice));

        vm.prank(keeper);
        vm.expectRevert();
        vault.fulfillEpoch();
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
        vm.expectRevert(abi.encodeWithSelector(VifiUSDC.AlreadyFulfilled.selector, uint64(1)));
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
        vm.expectRevert(abi.encodeWithSelector(VifiUSDC.ExceedsClaimable.selector, uint256(1), uint256(0)));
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
        vm.expectRevert(abi.encodeWithSelector(VifiUSDC.NotAuthorized.selector, alice));
        vault.redeem(1, bob, alice);
    }

    function test_claim_revertsBeyondTheClaimableAmount() public {
        _deposit(alice, 10_000 * ONE_USDC);
        _request(alice, vault.balanceOf(alice));
        _fulfilNext();

        uint256 claimable = vault.maxRedeem(alice);
        vm.prank(alice);
        vm.expectRevert();
        vault.redeem(claimable + 1, alice, alice);
    }

    function test_claim_revertsWhilePaused() public {
        _deposit(alice, 10_000 * ONE_USDC);
        _request(alice, vault.balanceOf(alice));
        _fulfilNext();

        metaVifi.setPaused(true);
        vm.prank(alice);
        vm.expectRevert(VifiUSDC.ProtocolPaused.selector);
        vault.redeem(1, alice, alice);
    }
}

contract VifiUSDCViewTest is VifiUSDCFixture {
    function test_asyncPreviews_revert() public {
        vm.expectRevert(VifiUSDC.AsyncFlowHasNoPreview.selector);
        vault.previewRedeem(1e18);
        vm.expectRevert(VifiUSDC.AsyncFlowHasNoPreview.selector);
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
        vm.expectRevert(abi.encodeWithSelector(VifiUSDC.FeeAboveCap.selector, uint16(101), uint16(100)));
        vault.setFees(101, 0, 0, 0);
        vm.expectRevert(abi.encodeWithSelector(VifiUSDC.FeeAboveCap.selector, uint16(2001), uint16(2000)));
        vault.setFees(0, 0, 0, 2001);

        // Zero stays legal in both directions: there is deliberately no compiled floor.
        vault.setFees(100, 100, 200, 2000);
        vault.setFees(0, 0, 0, 0);
    }

    function test_feeSetters_areGated() public {
        vm.prank(alice);
        vm.expectRevert(VifiUSDC.NotDeployer.selector);
        vault.setFees(1, 0, 0, 0);

        vm.prank(alice);
        vm.expectRevert(VifiUSDC.NotDeployer.selector);
        vault.setEpochTiming(1 days, 1 days);
    }

    function test_epochTiming_refusesAnOrderingThatSpillsAcrossBatches() public {
        vm.expectRevert(
            abi.encodeWithSelector(VifiUSDCStorage.CooldownExceedsEpochLength.selector, uint64(10 days), uint64(5 days))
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

    /// @dev A surface the vault does not implement must answer false. ERC-7575 is the live case:
    /// `share()` answers the part of it this vault needs, and claiming the whole id on that basis
    /// would route an integrator into a surface that is not there.
    function test_supportsInterface_refusesWhatIsNotImplemented() public view {
        assertFalse(vault.supportsInterface(0xffffffff), "claimed the ERC-165 invalid sentinel");
        assertFalse(vault.supportsInterface(bytes4(0)), "claimed the zero id");
    }

    function test_share_isTheVaultItself() public view {
        assertEq(vault.share(), address(vault), "share token is not this contract");
    }

    /// @dev The ids are worth printing once: they are what an integrator hardcodes, and nothing
    /// else in the suite would show them changing.
    function test_interfaceIds_areRecorded() public pure {
        console.log("IERC165        ", vm.toString(type(IERC165).interfaceId));
        console.log("IERC4626       ", vm.toString(type(IERC4626).interfaceId));
        console.log("IERC7540Operator", vm.toString(type(IERC7540Operator).interfaceId));
        console.log("IERC7540Redeem ", vm.toString(type(IERC7540Redeem).interfaceId));
    }
}

/// @notice The boundary itself: every call vifiUSDC makes lands on a function `MetaVifi` has.
/// @dev THE REST OF THIS FILE CANNOT SEE THIS. It runs against `MockMetaVifi`, which implements
/// whatever `IMetaVifiFloat` declares, so a selector `MetaVifi` drops passes every test above and
/// reverts in production. That happened once: `isPaused` moved off `MetaVifi` to `ViFiLens`
/// (`28331fa`) and the vault kept calling it. Naming `MetaVifi.<fn>.selector` makes such a drop
/// a build error here rather than a runtime revert there. `pausedUntil` is a public variable, and
/// its getter's selector is reachable only through an instance, hence the one `address(0)` cast.
contract VifiUSDCBoundaryTest is Test {
    function test_boundary_everyCallLandsOnMetaVifi() public view {
        assertEq(IMetaVifiFloat.nav.selector, MetaVifi.nav.selector, "nav");
        assertEq(IMetaVifiFloat.pausedUntil.selector, MetaVifi(address(0)).pausedUntil.selector, "pausedUntil");
        assertEq(IMetaVifiFloat.reserveFloat.selector, MetaVifi.reserveFloat.selector, "reserveFloat");
        assertEq(IMetaVifiFloat.putFloat.selector, MetaVifi.putFloat.selector, "putFloat");
        assertEq(IMetaVifiFloat.drawFloat.selector, MetaVifi.drawFloat.selector, "drawFloat");
        assertEq(IMetaVifiFloat.accrueManagerFee.selector, MetaVifi.accrueManagerFee.selector, "accrueManagerFee");
        // `marksClean()` is NOT covered: `MetaVifi` overloads it (per currency and aggregate), and
        // Solidity cannot name one overload's selector off the contract type.
    }
}

/// @notice The deposit side when the marks are not clean: the synchronous call refuses, and the
/// deposit enters through its own ERC-7540 request (Definition 11, amended 2026-09-21, docs#159).
/// @dev THE MOCK STARTS CLEAN, which is why every suite above this one runs unchanged. Each test
/// here dirties it explicitly with `setMarksDirty(true)`, the state of a deployment with a venue
/// not yet behind protocol#205's door.
contract VifiUSDCDepositRequestTest is VifiUSDCFixture {
    function _requestDeposit(address who, uint256 assets) internal returns (uint256 requestId) {
        vm.prank(who);
        return vault.requestDeposit(assets, who, who);
    }

    /// @dev Seeds the vault with a live holder so a price exists, then dirties the marks.
    function _seedThenDirty() internal {
        _deposit(alice, 100_000 * ONE_USDC);
        metaVifi.setMarksDirty(true);
    }

    /*···························· the synchronous call refuses ··························*/

    function test_deposit_revertsWhileMarksAreNotClean() public {
        _seedThenDirty();
        vm.prank(bob);
        vm.expectRevert(VifiUSDC.MarksNotClean.selector);
        vault.deposit(10_000 * ONE_USDC, bob);
    }

    /// @dev `mint` re-enters `deposit`, so it closes with it rather than slipping past.
    function test_mint_revertsWhileMarksAreNotClean() public {
        _seedThenDirty();
        vm.prank(bob);
        vm.expectRevert(VifiUSDC.MarksNotClean.selector);
        vault.mint(1e18, bob);
    }

    /// @dev ERC-4626 requires zero whenever `deposit` would revert, "even temporarily". An
    /// integrator that sized a deposit off `maxDeposit` must never be told it may deposit into a
    /// call that will revert.
    function test_maxDepositAndMaxMint_areZeroWhileMarksAreNotClean() public {
        _seedThenDirty();
        assertEq(vault.maxDeposit(bob), 0, "maxDeposit closes with the gate");
        assertEq(vault.maxMint(bob), 0, "and maxMint with it");

        metaVifi.setMarksDirty(false);
        assertEq(vault.maxDeposit(bob), type(uint256).max, "and both reopen when the marks clear");
    }

    /// @dev THE PRE-EXISTING GAP OF THE SAME KIND. `deposit` already reverted while paused but
    /// `maxDeposit` still answered the maximum; the same ERC-4626 clause covers it.
    function test_maxDeposit_isZeroWhilePaused() public {
        _deposit(alice, 100_000 * ONE_USDC);
        metaVifi.setPaused(true);
        assertEq(vault.maxDeposit(bob), 0, "a paused deposit is a closed one");
        assertEq(vault.maxMint(bob), 0, "and so is a paused mint");
    }

    /*································ the request is the way in ···························*/

    function test_requestDeposit_worksWhileMarksAreNotClean() public {
        _seedThenDirty();
        uint256 requestId = _requestDeposit(bob, 10_000 * ONE_USDC);
        assertEq(vault.pendingDepositRequest(requestId, bob), 10_000 * ONE_USDC, "queued, net of a zero fee");
        assertEq(vault.balanceOf(bob), 0, "and no shares yet: they are minted at the strike");
    }

    /// @dev INV3 holds on this path too: the cash reaches the float at request time, and the
    /// vault holds none of it.
    function test_requestDeposit_sendsTheCashToTheFloatAndHoldsNone() public {
        _seedThenDirty();
        uint256 floatBefore = metaVifi.aU();
        _requestDeposit(bob, 10_000 * ONE_USDC);
        assertEq(metaVifi.aU() - floatBefore, 10_000 * ONE_USDC, "stakes fund unstakes: it is in A_U now");
        assertEq(usdc.balanceOf(address(vault)), 0, "and the vault retains none (INV3)");
    }

    /// @dev THE NETTING, AND THE TEST THAT FAILS WITHOUT IT. The request's dollars are in `nav()`
    /// from the moment it lands, but no share backs them until the strike. Priced off the gross
    /// number, the existing holder would capture them; `pendingDepositAssets` is what stops that.
    /// Proven to have teeth by mutation: dropping it from `liveNav` moves this price up by the
    /// whole request.
    function test_requestDeposit_doesNotMoveThePriceBeforeTheStrike() public {
        _seedThenDirty();
        uint256 before = vault.sharePrice();
        _requestDeposit(bob, 50_000 * ONE_USDC);
        assertEq(vault.sharePrice(), before, "a pending deposit is not the existing holders' to keep");
    }

    /*································ the strike and the claim ····························*/

    /// @dev PROPOSITION 10 FOR THE BATCH: releasing the pending dollars and minting their shares
    /// at the same moment leaves `p` where it was, to rounding in the vault's favour.
    function test_fulfilEpoch_depositBatchLeavesThePriceUnchanged() public {
        _seedThenDirty();
        _requestDeposit(bob, 50_000 * ONE_USDC);
        uint256 before = vault.sharePrice();

        _fulfilNext();

        assertApproxEqAbs(vault.sharePrice(), before, 1, "the strike mints at p and leaves p alone");
    }

    /// @dev "A synchronous deposit and a requested one price off the same N", literally. The
    /// expected count is the synchronous path's OWN preview at the strike's state, rather than a
    /// restatement of its formula: restating it is how this test first disagreed with the
    /// contract, over a virtual-offset constant it had copied wrong. `previewDeposit` is ungated
    /// arithmetic, so it answers even while the synchronous call itself would refuse.
    /// @dev Read after the request and before the strike, which is the state the strike prices
    /// off: the request is already netted out of `N_live`, no redemption batch is queued, and
    /// every fee is zero, so nothing moves between this read and `fulfillEpoch`.
    function test_requestedDeposit_mintsWhatASynchronousOneWouldAtTheStrike() public {
        _seedThenDirty();
        uint256 requestId = _requestDeposit(bob, 50_000 * ONE_USDC);

        uint256 expected = vault.previewDeposit(50_000 * ONE_USDC);

        _fulfilNext();

        vm.prank(bob);
        vault.mint(expected, bob, bob);
        assertEq(vault.balanceOf(bob), expected, "the whole slice, at the synchronous path's own count");
        assertEq(vault.claimableDepositRequest(requestId, bob), 0, "and nothing left over");
    }

    function test_claim_refusesBeforeTheStrike() public {
        _seedThenDirty();
        _requestDeposit(bob, 10_000 * ONE_USDC);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(VifiUSDC.ExceedsClaimable.selector, uint256(1), uint256(0)));
        vault.mint(1, bob, bob);
    }

    /// @dev Two controllers in one batch each get their own slice, pro rata to what they put in,
    /// and the views move from pending to claimable to empty.
    function test_claim_splitsTheBatchProRataAndTheViewsFollow() public {
        _seedThenDirty();
        uint256 requestId = _requestDeposit(bob, 30_000 * ONE_USDC);
        _requestDeposit(carol, 10_000 * ONE_USDC);

        _fulfilNext();

        assertEq(vault.pendingDepositRequest(requestId, bob), 0, "struck: nothing pending");
        uint256 bobClaimable = vault.claimableDepositRequest(requestId, bob);
        uint256 carolClaimable = vault.claimableDepositRequest(requestId, carol);
        assertApproxEqAbs(bobClaimable, 30_000 * ONE_USDC, 1, "bob can claim what he requested");
        assertApproxEqAbs(carolClaimable, 10_000 * ONE_USDC, 1, "and carol hers");

        vm.prank(bob);
        uint256 bobShares = vault.deposit(bobClaimable, bob, bob);
        vm.prank(carol);
        uint256 carolShares = vault.deposit(carolClaimable, carol, carol);
        assertApproxEqRel(bobShares, carolShares * 3, 1e12, "three times the assets, three times the shares");
    }

    /// @dev An operator the controller approved may claim on its behalf; a stranger may not.
    function test_claim_isTheControllersOrItsOperators() public {
        _seedThenDirty();
        _requestDeposit(bob, 10_000 * ONE_USDC);
        _fulfilNext();

        vm.prank(carol);
        vm.expectRevert(abi.encodeWithSelector(VifiUSDC.NotAuthorized.selector, bob));
        vault.mint(1e18, carol, bob);
    }

    /*·········································· ERC-165 ·········································*/

    /// @dev NOT CLAIMED, AND DELIBERATELY. `IERC7540Deposit` says a vault's `deposit`/`mint`
    /// claim asynchronous requests; here the two-argument forms mint synchronously and only the
    /// three-argument overloads claim. Advertising the id would publish a surface this contract
    /// only half has -- the same call made for ERC-7575.
    function test_supportsInterface_doesNotClaimAsyncDeposit() public view {
        // Derived rather than written down, the same way every id this contract DOES claim is:
        // the XOR of the interface's five selectors. It comes out at 0xce3bbe50, ERC-7540's
        // published IERC7540Deposit constant, so the derivation and the standard agree.
        bytes4 asyncDeposit = bytes4(keccak256("requestDeposit(uint256,address,address)"))
            ^ bytes4(keccak256("pendingDepositRequest(uint256,address)"))
            ^ bytes4(keccak256("claimableDepositRequest(uint256,address)"))
            ^ bytes4(keccak256("deposit(uint256,address,address)")) ^ bytes4(keccak256("mint(uint256,address,address)"));
        assertEq(asyncDeposit, bytes4(0xce3bbe50), "the derivation matches the standard");
        assertFalse(vault.supportsInterface(asyncDeposit), "and the async-deposit id is not advertised");
    }

    /*············································ fuzz ···········································*/

    /// @dev The netting, over any request size and any NAV move between seed and request: a
    /// pending deposit never moves the price, and the strike never moves it past rounding.
    function testFuzz_requestAndStrikeNeverMoveThePrice(uint256 seed, uint256 request, int256 move) public {
        seed = bound(seed, 1_000 * ONE_USDC, 500_000 * ONE_USDC);
        request = bound(request, ONE_USDC, 500_000 * ONE_USDC);
        // USDC-6, the unit `markNav` books in: NAV may fall by up to half or rise by up to 100%.
        move = bound(move, -int256(seed / 2), int256(seed));

        _deposit(alice, seed);
        metaVifi.markNav(move);
        metaVifi.setMarksDirty(true);

        uint256 before = vault.sharePrice();
        _requestDeposit(bob, request);
        assertEq(vault.sharePrice(), before, "pending is netted out exactly");

        _fulfilNext();
        assertApproxEqAbs(vault.sharePrice(), before, 1, "and the strike mints at p");
    }
}
