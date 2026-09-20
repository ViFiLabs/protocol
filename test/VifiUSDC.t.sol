// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {VifiUSDC} from "src/VifiUSDC.sol";
import {VifiUSDCStorage} from "src/VifiUSDCStorage.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {MockVifiCore} from "test/utils/MockVifiCore.sol";

/// @notice The shared rig: a core, an asset, a vault bound to both, and funded actors.
abstract contract VifiUSDCFixture is Test {
    MockUSDC internal usdc;
    MockVifiCore internal core;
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
        core = new MockVifiCore(IERC20(address(usdc)));
        vault = new VifiUSDC(address(core), address(usdc), COOLDOWN, EPOCH_LENGTH);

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
        assertEq(core.aU(), 1000 * ONE_USDC, "assets did not reach the float");
        assertEq(usdc.balanceOf(address(vault)), 0, "INV3: vault retained USDC");
    }

    function test_deposit_revertsBelowTheFirstDepositFloor() public {
        vm.prank(alice);
        vm.expectRevert();
        vault.deposit(ONE_USDC - 1, alice);
    }

    function test_deposit_revertsWhilePaused() public {
        core.setPaused(true);
        vm.prank(alice);
        vm.expectRevert(VifiUSDC.ProtocolPaused.selector);
        vault.deposit(1000 * ONE_USDC, alice);
    }

    function test_deposit_revertsOnZero() public {
        vm.prank(alice);
        vm.expectRevert(VifiUSDC.ZeroAssets.selector);
        vault.deposit(0, alice);
    }

    /// @dev INV9. NAV is read off the core's booked ledgers rather than a token balance, so a
    /// donation to either address is inert -- which is what kills the classic 4626 inflation
    /// vector at the root rather than merely bounding it.
    function test_donation_movesNeitherNavNorPrice() public {
        _deposit(alice, 1000 * ONE_USDC);
        uint256 priceBefore = vault.sharePrice();
        uint256 navBefore = vault.liveNav();

        usdc.mint(address(this), 500_000 * ONE_USDC);
        assertTrue(usdc.transfer(address(vault), 250_000 * ONE_USDC));
        assertTrue(usdc.transfer(address(core), 250_000 * ONE_USDC));

        assertEq(vault.liveNav(), navBefore, "INV9: donation moved NAV");
        assertEq(vault.sharePrice(), priceBefore, "INV9: donation moved the price");
    }

    /// @dev The share-side half of the E-10 surface, which the donation guard does not cover.
    function test_inflationAttempt_isBoundedByTheOffset() public {
        _deposit(alice, ONE_USDC); // the smallest legal seed
        usdc.mint(address(this), 100_000 * ONE_USDC);
        assertTrue(usdc.transfer(address(core), 100_000 * ONE_USDC)); // inert, but try anyway

        uint256 victimShares = _deposit(bob, 10_000 * ONE_USDC);
        assertGt(victimShares, 0, "victim rounded to zero: inflation succeeded");
    }

    /// @dev The no-regression bar, stated as a test. `MetaVifiFloatStrategy` is the LP surface
    /// this replaces, and its protection is that a deposit credits a STORED total by exactly the
    /// assets taken, so deposit-time manipulation is impossible rather than merely guarded. The
    /// same property has to hold here: moving a mark by any amount, in either direction, must not
    /// change what a depositor mints in that block.
    function testFuzz_markMovement_cannotChangeWhatADepositMints(int256 shove) public {
        shove = bound(shove, -900_000e6, 900_000e6);

        _deposit(alice, 100_000 * ONE_USDC);
        core.seedBook(1_000_000 * ONE_USDC);
        core.resyncNav();

        uint256 quoted = vault.previewDeposit(10_000 * ONE_USDC);

        // The attacker moves the live marks arbitrarily, in whichever direction pays.
        core.markNav(shove);
        assertEq(vault.previewDeposit(10_000 * ONE_USDC), quoted, "a mark move changed the quote");

        uint256 minted = _deposit(bob, 10_000 * ONE_USDC);
        assertEq(minted, quoted, "a mark move changed what was minted");
    }

    /// @dev And the other half: the marks DO reach the price, just on the keeper's schedule and
    /// glided, so a resync cannot step it either.
    function test_resync_glidesTheMarkInRatherThanSteppingIt() public {
        _deposit(alice, 100_000 * ONE_USDC);
        core.setUnlockPeriod(10 days);
        core.resyncNav();

        uint256 before = vault.sharePrice();
        core.seedBook(100_000 * ONE_USDC); // a real, correct gain
        core.resyncNav();

        assertEq(vault.sharePrice(), before, "the resync stepped the price");

        // Absolute offsets from one captured start, NOT `block.timestamp + delta` twice. Under
        // `via_ir` the optimizer treats TIMESTAMP as loop-invariant and shares the read across
        // the `vm.warp` cheatcode between them, so the second warp silently re-targets the same
        // instant and the test passes on a clock that never moved.
        uint256 start = block.timestamp;

        vm.warp(start + 5 days);
        uint256 half = vault.sharePrice();
        assertGt(half, before, "nothing unlocked");

        vm.warp(start + 10 days);
        uint256 complete = vault.sharePrice();
        assertGt(complete, half, "the glide did not complete");

        vm.warp(start + 30 days);
        assertEq(vault.sharePrice(), complete, "the price kept moving past the unlock window");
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
        core.writeDownVaultClaim(core.aU() + core.bookValue());
        // A write-down is a MARK, not a flow, so it reaches the settled figure only through a
        // resync -- which is the whole protection and is why it has to be done explicitly here.
        core.resyncNav();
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
    /// @dev The settled/live seam, pinned as accepted behaviour rather than left implicit. The
    /// deposit path prices on the settled figure and fulfilment on the live one, so the two can
    /// disagree -- and a resync is what closes the gap. Both halves are asserted here so that a
    /// change to either read shows up as a failing test rather than as a silent widening.
    function test_settledLiveSeam_closesOnResync() public {
        _deposit(alice, 100_000 * ONE_USDC);
        core.resyncNav();
        assertEq(vault.liveNav(), vault.totalAssets() * 1e12, "a fresh resync left a gap");

        // Marks move; the settled figure deliberately does not follow until a resync.
        core.seedBook(50_000 * ONE_USDC);
        assertGt(vault.liveNav(), vault.totalAssets() * 1e12, "the settled read tracked a mark");

        core.resyncNav();
        assertEq(vault.liveNav(), vault.totalAssets() * 1e12, "the resync did not close the gap");
    }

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
        core.setDeliverableCap(core.aU() / 3, true);
        _fulfilNext();

        (,,,, uint256 obligation, uint256 paid) = _epochView(1);
        assertLt(paid, obligation, "fixture funded the epoch in full");

        uint256 aliceClaimable = vault.claimableRedeemRequest(1, alice);
        uint256 bobClaimable = vault.claimableRedeemRequest(1, bob);
        assertApproxEqRel(aliceClaimable, bobClaimable, 1e12, "pro-rata split was uneven");

        // The price does not move as the rest arrives.
        (,,, uint256 priceBefore,,) = _epochView(1);
        core.setDeliverableCap(0, false);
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

        core.setDeliverableCap(1, true);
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
        core.writeDownVaultClaim(core.aU() + core.bookValue());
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

        core.setPaused(true);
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

        core.setDeliverableCap(core.aU() / 4, true);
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

        core.setDeliverableCap(core.aU() / 2, true);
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

        assertEq(core.purse(), 0, "INV8: a dormant configuration credited the purse");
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
        assertEq(core.purse(), expectedFee, "entry fee did not reach the purse");
        assertEq(core.aU(), assets - expectedFee, "float did not receive the net");
    }
}
