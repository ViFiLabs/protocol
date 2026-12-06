// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {AycMarkOrderHarness} from "test/AYCMarkOrder.t.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";

/// @notice What a written-down venue owes back, from the write-down to the recovery: a payout that books a gain
/// back lowers the amount, a removal stores it, and the recovery claims at most it, once, into the pending gain that
/// the next mark books
/// @dev The core is the library harness over two venues. The first venue goes stale, which a mark stamps and a
/// write-down accepts, and it still pays a pull. The second venue holds the rest of the books, so the backing stays
/// above the claims unless a test silences it
contract AYCWrittenOffRecoveryTest is Test {
    uint256 internal constant FIRST_IN = 5e6;
    uint256 internal constant SECOND_IN = 95e6;
    uint256 internal constant WINDOW = 7 days;
    uint256 internal constant MAX_AGE = 21 days;
    uint256 internal constant START = 1_700_000_000;

    event AdapterRecovered(address indexed adapter, uint256 redeemed, uint256 claimed);

    AdapterAssetMock internal asset;
    AycMarkOrderHarness internal core;
    FaultyAYCAdapter internal first;
    FaultyAYCAdapter internal second;

    function setUp() public {
        vm.warp(START);
        asset = new AdapterAssetMock();
        core = new AycMarkOrderHarness(IERC20(address(asset)));
        first = new FaultyAYCAdapter(address(core), address(asset));
        second = new FaultyAYCAdapter(address(core), address(asset));
        asset.mint(address(core), FIRST_IN + SECOND_IN);
        core.list(address(first), FIRST_IN);
        core.list(address(second), SECOND_IN);
        core.deploy(address(first), FIRST_IN);
        core.deploy(address(second), SECOND_IN);
    }

    /// @dev The first venue's price goes stale, a mark stamps it, its freeze window passes and the Curator writes it
    /// down to zero
    function _writeDownFirst() internal {
        first.setPriceUpdatedAt(vm.getBlockTimestamp() - MAX_AGE - 1);
        core.mark();
        vm.warp(vm.getBlockTimestamp() + WINDOW);
        core.writeDown(address(first), 0);
        assertEq(core.writtenDownOf(address(first)), FIRST_IN, "fixture: the whole position is written down");
    }

    /// @dev As _writeDownFirst, for a venue whose watermark is above its principal
    function _writeDownFirst(uint256 watermark) internal {
        first.setPriceUpdatedAt(vm.getBlockTimestamp() - MAX_AGE - 1);
        core.mark();
        vm.warp(vm.getBlockTimestamp() + WINDOW);
        core.writeDown(address(first), 0);
        assertEq(core.writtenDownOf(address(first)), watermark, "fixture: the watermark is written down");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                A payout book-back and the amount           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A payout from the written-down venue books value back through the pending gain, so what the venue still
    /// owes falls by it. The recovery then claims only the rest, and the venue's whole book-back is what was written
    /// down
    function test_payout_bookBackLowersTheWrittenDownAmountSoTheRecoveryClaimsOnlyTheRest() public {
        _writeDownFirst();
        uint256 paid = 2e6;
        core.pay(paid);
        assertEq(core.pendingGain(), paid, "the payout carries the value above the zero watermark");
        assertEq(core.writtenDownOf(address(first)), FIRST_IN - paid, "and lowers what the venue owes");

        assertEq(core.mark(), paid, "the mark books it");
        assertEq(core.writtenDownOf(address(first)), FIRST_IN - paid, "once");

        core.forceDelist(address(first));
        assertEq(core.writtenOffOf(address(first)), FIRST_IN - paid, "the removal stores the rest");

        // A donation brings the adapter back to its old size, and the recovery still claims only the amount owed.
        asset.mint(address(first), paid);
        (uint256 redeemed, uint256 claimed) = core.recover(address(first));
        assertEq(redeemed, FIRST_IN, "the adapter paid its balance");
        assertEq(claimed, FIRST_IN - paid, "the recovery claims the rest and no more");
        assertEq(core.writtenOffOf(address(first)), 0);
        assertEq(paid + claimed, FIRST_IN, "the book-back is what was written down");
    }

    /// @dev A payout above what is owed lowers it to zero and no further
    function test_payout_bookBackPastTheWrittenDownAmountLeavesZero() public {
        _writeDownFirst();
        // The venue gains value above what it was written down by, so a payout can pass the amount owed.
        asset.mint(address(first), 1e6);
        core.pay(FIRST_IN + 1e6 - 1);
        assertEq(core.writtenDownOf(address(first)), 0);
    }

    /// @dev A venue written down to a value above zero, then paid above that value: only the part of the pull above
    /// the lowered watermark is a gain, so only that part is carried into the pending gain and only that part lowers
    /// what the venue still owes. The rest of the pull is the venue's own lowered value
    function test_payout_aPartialWriteDownLowersTheOwedAmountByTheCarriedGainOnly() public {
        first.setPriceUpdatedAt(vm.getBlockTimestamp() - MAX_AGE - 1);
        core.mark();
        vm.warp(vm.getBlockTimestamp() + WINDOW);
        uint256 w = 2e6;
        core.writeDown(address(first), w);
        assertEq(core.writtenDownOf(address(first)), FIRST_IN - w, "fixture: written down from 5 to 2");

        uint256 pull = 4e6;
        core.pay(pull);

        assertEq(core.pendingGain(), pull - w, "the pull above the lowered watermark is carried");
        assertEq(core.writtenDownOf(address(first)), FIRST_IN - w - (pull - w), "and only that lowers what is owed");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The recovery and the slack               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A recovery credits nothing, whatever the backing: the whole claim joins the pending gain and the written-off
    /// amount is spent. The next mark books it against the slack it finds
    function test_recover_claimsTheWholeAmountIntoThePendingGainAndTheNextMarkBooksIt() public {
        _writeDownFirst();
        core.forceDelist(address(first));
        uint256 escrowBefore = core.escrow();

        vm.expectEmit(true, false, false, true, address(core));
        emit AdapterRecovered(address(first), FIRST_IN, FIRST_IN);
        (uint256 redeemed, uint256 claimed) = core.recover(address(first));

        assertEq(redeemed, FIRST_IN, "the adapter paid");
        assertEq(claimed, FIRST_IN, "the whole claim");
        assertEq(core.escrow(), escrowBefore, "the recovery credited nothing");
        assertEq(core.pendingGain(), FIRST_IN, "the claim is pending");
        assertEq(core.writtenOffOf(address(first)), 0, "the written-off amount is spent");

        assertEq(core.mark(), FIRST_IN, "the next mark books the whole claim");
        assertEq(core.escrow(), escrowBefore + FIRST_IN);
        assertEq(core.pendingGain(), 0);

        (redeemed, claimed) = core.recover(address(first));
        assertEq(redeemed + claimed, 0, "a second recovery finds nothing to redeem or claim");
        assertEq(core.mark(), 0, "and the claim does not book twice");
    }

    /// @dev While another venue is silent the mark finds no slack, so the claim waits in the pending gain and books at
    /// the first mark that finds it
    function test_recover_whileAnotherVenueIsSilentTheClaimWaitsForTheMarkThatFindsTheSlack() public {
        _writeDownFirst();
        core.forceDelist(address(first));
        uint256 escrowBefore = core.escrow();
        second.setUnreadable(true);

        (, uint256 claimed) = core.recover(address(first));
        assertEq(claimed, FIRST_IN);

        assertEq(core.mark(), 0, "a silent venue backs no gain, so the mark books nothing");
        assertEq(core.escrow(), escrowBefore, "the escrow did not move");
        assertEq(core.pendingGain(), FIRST_IN, "the claim waits");

        second.setUnreadable(false);
        assertEq(core.mark(), FIRST_IN, "the mark that finds the slack books the whole claim");
        assertEq(core.escrow(), escrowBefore + FIRST_IN);
        assertEq(core.pendingGain(), 0);
    }

    /// forge-config: default.fuzz.runs = 256
    /// forge-config: pr.fuzz.runs = 256
    /// forge-config: ci.fuzz.runs = 256
    /// forge-config: nightly.fuzz.runs = 256
    /// @dev Over any payout, any donation and a silent second venue at the recovery, what the venue books back over
    /// its life, through the payout, the recovery and the marks, is at most what was written down, and nothing is left
    /// to carry once the venues answer
    function test_fuzz_theBookBackOverTheVenuesLifeIsAtMostWhatWasWrittenDown(
        uint256 paySeed,
        uint256 donationSeed,
        bool secondSilent
    ) public {
        _writeDownFirst();
        // A payout that empties the venue makes it read a trusted zero, which clears its silence, so it pays less.
        uint256 paid = bound(paySeed, 0, FIRST_IN - 1);
        uint256 donation = bound(donationSeed, 0, 3e6);
        uint256 escrowStart = core.escrow();
        if (paid != 0) core.pay(paid);
        core.mark();
        core.forceDelist(address(first));
        asset.mint(address(first), donation);
        if (secondSilent) second.setUnreadable(true);
        core.recover(address(first));
        second.setUnreadable(false);
        core.mark();

        // The payout took its amount out of the escrow, so what the venue booked back is the escrow gain plus it.
        uint256 booked = core.escrow() + paid - escrowStart;
        assertLe(booked, FIRST_IN, "no more than was written down");
        assertEq(core.writtenOffOf(address(first)), 0, "the amount is spent");
        assertEq(core.pendingGain(), 0, "nothing is left to carry");
        assertEq(core.residual(), 0, "the books stay inside the backing");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  What a removal stores and clears          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A venue whose watermark carried booked gain is written down by more than its principal. The amount it
    /// owes at removal is the larger of the two, and the recovery books all of it
    function test_retire_theWrittenDownAmountAboveThePrincipalIsWhatTheVenueOwes() public {
        uint256 gain = FIRST_IN / 10;
        asset.mint(address(first), gain);
        assertEq(core.mark(), gain, "fixture: the gain books, so the watermark is above the principal");
        _writeDownFirst(FIRST_IN + gain);
        first.setPriceUpdatedAt(vm.getBlockTimestamp());

        first.lose(FIRST_IN + gain);
        core.closeVenue(address(first));
        core.delist(address(first));

        assertTrue(core.retiredOf(address(first)));
        assertEq(
            core.writtenOffOf(address(first)),
            FIRST_IN + gain,
            "the larger of the principal and the written-down amount"
        );

        asset.mint(address(first), FIRST_IN + gain);
        (, uint256 claimed) = core.recover(address(first));
        assertEq(claimed, FIRST_IN + gain, "the recovery claims all of what was written down");
    }

    /// @dev The venue's principal is gone and its value reads zero, so the ordinary delisting applies. It clears the
    /// amount the venue still owed, which no retirement then stores
    function test_delist_anOrdinaryDelistingClearsTheWrittenDownAmount() public {
        _writeDownFirst();
        first.lose(2e6);
        core.pay(3e6);
        assertEq(first.principal(), 0, "fixture: the payout emptied the position");
        assertGt(core.writtenDownOf(address(first)), 0, "fixture: the venue still owes what it lost");

        core.delist(address(first));

        assertEq(core.writtenDownOf(address(first)), 0, "the amount does not outlive the row");
        assertFalse(core.retiredOf(address(first)), "no basis, so the venue is not retired");
        assertEq(core.writtenOffOf(address(first)), 0, "and nothing is stored");
    }

    /// @dev The adapter holds more than the value the core counts for it, so the recovery returns the whole balance:
    /// the sweep runs once the position is out. The claim is still capped by the amount owed, and so is the booking
    function test_recover_returnsValueAboveThePrincipalAndClaimsOnlyWhatWasOwed() public {
        _writeDownFirst();
        core.forceDelist(address(first));
        uint256 donation = 3e6;
        asset.mint(address(first), donation);
        uint256 escrowBefore = core.escrow();

        vm.expectEmit(true, false, false, true, address(core));
        emit AdapterRecovered(address(first), FIRST_IN + donation, FIRST_IN);
        (uint256 redeemed, uint256 claimed) = core.recover(address(first));

        assertEq(redeemed, FIRST_IN + donation, "the recovery returns value above the principal");
        assertEq(asset.balanceOf(address(first)), 0, "and nothing is left in the adapter");
        assertEq(claimed, FIRST_IN, "the claim is capped by the amount owed");
        assertEq(core.pendingGain(), FIRST_IN, "and so is the pending gain");
        assertEq(core.mark(), FIRST_IN, "the mark books the claim");
        assertEq(core.escrow() - escrowBefore, FIRST_IN);
        assertEq(core.mark(), 0, "the donation books no more");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    A venue that cannot answer              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A trusted venue that reads zero but cannot say what its principal is is not known to be empty, so a
    /// mark keeps its watermark. Only a venue that answers that it holds no basis loses it
    function test_mark_aVenueThatCannotAnswerItsPrincipalKeepsItsWatermark() public {
        AycMarkOrderHarness solo = new AycMarkOrderHarness(IERC20(address(asset)));
        GasScriptedVenue probe = new GasScriptedVenue(address(solo), address(asset));
        asset.mint(address(solo), 100e6);
        solo.list(address(probe), FIRST_IN);
        solo.deploy(address(probe), FIRST_IN);
        probe.lose(FIRST_IN);
        // A donation backs the whole fall, so the mark books nothing and either keeps the watermark or clears it.
        asset.mint(address(solo), FIRST_IN);
        probe.script(IBaseAYCAdapter.principal.selector, GasScriptedVenue.Mode.Revert, 0);

        assertEq(solo.mark(), 0);

        assertEq(solo.markedOf(address(probe)), FIRST_IN, "the watermark stays");
    }
}
