// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {AycMarkOrderHarness} from "test/AYCMarkOrder.t.sol";
import {SilentVenueWriteDownBase} from "test/SilentVenueWriteDown.t.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {WipeableVault} from "test/utils/WipeableVault.sol";

/// @notice A loss that a mark books against a venue counts as owed by that venue, as a Curator write-down does, so a
/// venue that read zero through its marks and then went silent is force-delisted owing what the books took, and the
/// recovery books it back. A loss that unrecognized gain absorbed is not owed: nobody paid it
contract AYCMarkLossOwedTest is Test {
    uint256 internal constant DEPOSIT = 3e6;
    // The float and the escrow the harness opens with, USDC 6 dp.
    uint256 internal constant FLOAT = 10e6;
    uint256 internal constant ESCROW = 90e6;
    uint256 internal constant FREEZE = 7 days;

    AdapterAssetMock internal asset;
    AycMarkOrderHarness internal core;
    FaultyAYCAdapter internal venue;

    function setUp() public {
        vm.warp(1_700_000_000);
        asset = new AdapterAssetMock();
        core = new AycMarkOrderHarness(IERC20(address(asset)));
        venue = new FaultyAYCAdapter(address(core), address(asset));
        asset.mint(address(core), FLOAT + ESCROW);
        core.list(address(venue), 20e6);
        core.deploy(address(venue), DEPOSIT);
    }

    function _owed() internal view returns (uint256) {
        return core.writtenDownOf(address(venue));
    }

    /// @dev The venue goes silent, one mark stamps it, the freeze window passes and the Curator removes it
    function _silentThenForceDelisted() internal {
        venue.setUnreadable(true);
        core.mark();
        vm.warp(block.timestamp + FREEZE);
        core.forceDelist(address(venue));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  What a mark's loss records                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_markLoss_aLossTheVaultClaimAbsorbedIsOwed() public {
        venue.lose(DEPOSIT);
        core.mark();

        assertEq(core.aU(), FLOAT - DEPOSIT, "the float took the loss");
        assertEq(core.markedOf(address(venue)), 0, "the watermark fell to zero");
        assertEq(_owed(), DEPOSIT, "and the venue owes what the books took");
    }

    function test_markLoss_aPartialLossIsOwedByWhatTheWatermarkFell() public {
        venue.lose(1e6);
        core.mark();

        assertEq(core.markedOf(address(venue)), DEPOSIT - 1e6);
        assertEq(_owed(), 1e6);
    }

    /// @dev Unrecognized gain covers the loss first: the books take nothing and the watermark stays, so nothing is owed
    function test_markLoss_aLossThatSlackAbsorbedIsNotOwed() public {
        asset.mint(address(core), DEPOSIT);
        venue.lose(DEPOSIT);
        core.mark();

        assertEq(core.aU(), FLOAT, "the float is untouched");
        assertEq(core.markedOf(address(venue)), DEPOSIT, "the watermark stays");
        assertEq(_owed(), 0, "nothing was paid, so nothing is owed");
    }

    /// @dev Slack covers 1e6 of a 3e6 loss: the books take the other 2e6, which the venue owes
    function test_markLoss_onlyThePartPastTheSlackIsOwed() public {
        asset.mint(address(core), 1e6);
        venue.lose(DEPOSIT);
        core.mark();

        assertEq(core.aU(), FLOAT - 2e6, "the float took the part past the slack");
        assertEq(core.markedOf(address(venue)), 1e6, "the watermark fell by the same part");
        assertEq(_owed(), 2e6);
    }

    /// @dev Losses booked by different marks add up
    function test_markLoss_lossesBookedByDifferentMarksAdd() public {
        venue.lose(1e6);
        core.mark();
        venue.lose(1e6);
        core.mark();

        assertEq(_owed(), 2e6, "the second loss adds to the first");
        assertEq(core.markedOf(address(venue)), DEPOSIT - 2e6);
    }

    /// @dev A loss after a gain that booked back is owed again: the amount follows the venue's whole history
    function test_markLoss_aLossAfterAGainThatBookedBackIsOwedAgain() public {
        venue.lose(2e6);
        core.mark();
        asset.mint(address(venue), 1e6);
        core.mark();
        assertEq(_owed(), 1e6, "fixture: the gain booked back half of it");
        venue.lose(1e6);
        core.mark();

        assertEq(_owed(), 2e6, "the new loss is owed on top of what is left");
    }

    /// @dev Two marks over the same loss record it once
    function test_markLoss_aSecondMarkOverTheSameLossRecordsNothingMore() public {
        venue.lose(DEPOSIT);
        core.mark();
        core.mark();

        assertEq(_owed(), DEPOSIT);
    }

    /// @dev A Curator write-down records its fall once: the loss it sends through the mark's loss branch is not added
    /// a second time
    function test_writeDown_recordsItsFallOnceNotAlsoAsAMarkLoss() public {
        venue.setUnreadable(true);
        core.mark();
        vm.warp(block.timestamp + FREEZE);
        core.writeDown(address(venue), 1e6);

        assertEq(core.markedOf(address(venue)), 1e6);
        assertEq(_owed(), DEPOSIT - 1e6, "the fall is recorded once");
    }

    /// @dev The venue pays back part of what the mark took out: a gain from it lowers what it owes, as today
    function test_markGain_aLaterGainLowersTheOwedAmount() public {
        venue.lose(DEPOSIT);
        core.mark();
        asset.mint(address(venue), 1e6);

        uint256 y = core.mark();

        assertEq(y, 1e6, "the gain books");
        assertEq(_owed(), DEPOSIT - 1e6, "and lowers what the venue owes");
    }

    /// @dev A venue that a payout empties keeps the loss it had as a watermark, and the next mark clears that watermark
    /// whole. The loss goes to the venue's amount only as far as the books paid it: the slack part stays out
    function _lossThenEmptiedByAPayout(uint256 loss, uint256 slack) internal {
        asset.mint(address(core), slack);
        venue.lose(loss);
        core.payFromVenues(DEPOSIT - loss);
        assertEq(venue.principal(), 0, "fixture: the payout emptied the venue");
        assertEq(core.markedOf(address(venue)), loss, "fixture: the loss stays on the watermark");
        assertEq(_owed(), 0, "fixture: nothing is owed before a mark");
    }

    function test_markLoss_anEmptiedVenueWhoseLossSlackAbsorbedOwesNothing() public {
        _lossThenEmptiedByAPayout(2e6, 2e6);

        core.mark();

        assertEq(core.markedOf(address(venue)), 0, "the mark clears the watermark");
        assertEq(core.aU(), FLOAT, "the books took nothing");
        assertEq(_owed(), 0, "so the venue owes nothing");
    }

    function test_markLoss_anEmptiedVenueOwesOnlyThePartPastTheSlack() public {
        _lossThenEmptiedByAPayout(2e6, 0.5e6);

        core.mark();

        assertEq(core.markedOf(address(venue)), 0, "the mark clears the watermark whole");
        assertEq(core.aU(), FLOAT - 1.5e6, "the float took the part past the slack");
        assertEq(_owed(), 1.5e6, "and the venue owes that part, not the watermark's fall");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             The forced delist and the recovery              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The case the ruling names: the mark takes the watermark to zero while the principal stands, the venue goes
    /// silent, the Curator force-delists it, and the venue pays later. The recovery claims what the LPs paid and the
    /// next mark books it back
    function test_forceDelist_aVenueMarkedToZeroThenSilentBooksItsClaimBackAfterTheRecovery() public {
        venue.lose(DEPOSIT);
        core.mark();
        assertEq(core.markedOf(address(venue)), 0, "fixture: marked to zero");
        assertGt(venue.principal(), 0, "fixture: the principal stands");
        _silentThenForceDelisted();
        assertEq(core.writtenOffOf(address(venue)), DEPOSIT, "the removal stores what the mark booked");
        assertEq(_owed(), 0, "and clears the registry-side amount");

        venue.setUnreadable(false);
        asset.mint(address(venue), DEPOSIT);
        (uint256 redeemed, uint256 claimed) = core.recover(address(venue));

        assertEq(redeemed, DEPOSIT);
        assertEq(claimed, DEPOSIT, "the recovery claims the whole booked loss");
        assertEq(core.writtenOffOf(address(venue)), 0);
        assertEq(core.pendingGain(), DEPOSIT, "into the pending gain only");
        assertEq(core.escrow(), ESCROW, "nothing is credited by the recovery itself");

        uint256 y = core.mark();

        assertEq(y, DEPOSIT, "the next mark books it back");
        assertEq(core.escrow(), ESCROW + DEPOSIT);
        assertEq(core.pendingGain(), 0);
        assertEq(core.residual(), 0, "inside the backing");
    }

    /// @dev What the venue pays above its booked loss is not claimed, so a donation to the adapter cannot book
    function test_forceDelist_aPaymentAboveTheBookedLossBooksOnlyTheLoss() public {
        venue.lose(DEPOSIT);
        core.mark();
        _silentThenForceDelisted();

        venue.setUnreadable(false);
        asset.mint(address(venue), DEPOSIT + 2e6);
        (uint256 redeemed, uint256 claimed) = core.recover(address(venue));

        assertEq(redeemed, DEPOSIT + 2e6);
        assertEq(claimed, DEPOSIT, "no more than was booked as lost");
        assertEq(core.mark(), DEPOSIT);
        assertEq(core.escrow(), ESCROW + DEPOSIT, "the excess stays unrecognized");
    }

    /// @dev A venue that pays back part of the loss through a payout and then goes silent owes only the rest. The
    /// pull leaves a basis in the adapter and the watermark at zero
    function test_forceDelist_aGainBeforeTheDelistLowersTheStoredAmount() public {
        venue.lose(DEPOSIT);
        core.mark();
        asset.mint(address(venue), 2e6);
        core.payFromVenues(1e6);
        assertEq(core.markedOf(address(venue)), 0, "fixture: back at zero");
        assertEq(_owed(), DEPOSIT - 1e6, "fixture: the payout's gain lowered the owed amount");
        _silentThenForceDelisted();

        assertEq(core.writtenOffOf(address(venue)), DEPOSIT - 1e6, "the removal stores the rest");

        venue.setUnreadable(false);
        asset.mint(address(venue), DEPOSIT);
        (, uint256 claimed) = core.recover(address(venue));
        assertEq(claimed, DEPOSIT - 1e6, "the recovery claims the rest and no more");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Bounded fuzz                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Over the loss, the slack that meets part of it, and a later gain: what the venue owes is what the
    /// watermark fell by, less what the gain booked, and the gain booked never exceeds the loss the books took
    function test_fuzz_markLoss_theOwedAmountIsTheBookedLossLessTheGainBookedBack(
        uint256 lossSeed,
        uint256 slackSeed,
        uint256 gainSeed
    ) public {
        uint256 loss = bound(lossSeed, 0, DEPOSIT);
        uint256 slack = bound(slackSeed, 0, loss);
        uint256 gain = bound(gainSeed, 0, loss);
        asset.mint(address(core), slack);
        venue.lose(loss);
        core.mark();

        uint256 booked = loss - slack;
        assertEq(core.markedOf(address(venue)), DEPOSIT - booked, "the watermark fell by what was booked");
        assertEq(_owed(), booked, "and so did the owed amount");
        assertEq(core.aU(), FLOAT - booked);

        asset.mint(address(venue), gain);
        uint256 y = core.mark();

        // The venue's value is above its watermark only past the slack that held the watermark up.
        assertEq(y, gain > slack ? gain - slack : 0, "the gain books past the watermark");
        assertLe(y, booked, "no more than was booked as lost");
        assertEq(_owed(), booked - y, "the owed amount fell by what booked");
    }

    /// @dev Over the loss the mark books, a gain before the delist and the size of the recovery: the claim never
    /// exceeds what remained owed, and everything booked back over the venue's life is at most what was booked as lost
    function test_fuzz_forceDelist_theBookBackOverTheLifeIsAtMostTheBookedLoss(
        uint256 depositSeed,
        uint256 gainSeed,
        uint256 recoverSeed
    ) public {
        // A second deposit raises the principal; the first stays so that the venue's basis exceeds the loss.
        uint256 extra = bound(depositSeed, 0, 5e6);
        if (extra != 0) core.deploy(address(venue), extra);
        uint256 principal = DEPOSIT + extra;
        venue.lose(principal);
        core.mark();
        assertEq(_owed(), principal, "fixture: the whole position is booked as lost");

        // The venue pays out `gain` of the `2 * gain` it holds, so its basis halves and its watermark stays zero.
        uint256 gain = bound(gainSeed, 0, principal / 2);
        if (gain != 0) {
            asset.mint(address(venue), 2 * gain);
            core.payFromVenues(gain);
            assertEq(core.pendingGain(), gain, "fixture: the payout's gain is pending");
        }
        assertEq(core.markedOf(address(venue)), 0, "fixture: back at zero");
        uint256 owed = _owed();
        assertEq(owed, principal - gain, "the gain lowered the owed amount");
        _silentThenForceDelisted();
        assertEq(core.writtenOffOf(address(venue)), owed, "the removal stores the owed amount");
        // The mark that stamped the silence booked the payout's gain, so that part of the book-back is done.
        uint256 pendingBefore = core.pendingGain();
        uint256 bookedEarly = gain - pendingBefore;

        uint256 paid = bound(recoverSeed, 0, 2 * principal);
        venue.setUnreadable(false);
        asset.mint(address(venue), paid);
        (uint256 redeemed, uint256 claimed) = core.recover(address(venue));
        assertEq(redeemed, paid + gain, "what the adapter held comes out");
        assertEq(claimed, Math.min(paid + gain, owed), "the claim is what came back, up to what was owed");
        assertEq(core.writtenOffOf(address(venue)), owed - claimed);

        uint256 y = core.mark();
        assertLe(y, pendingBefore + claimed, "a mark books no more than is pending");
        assertEq(core.pendingGain(), pendingBefore + claimed - y, "and the rest waits");
        assertLe(bookedEarly + y, principal, "the book-back over the life is at most the booked loss");
        assertEq(core.residual(), 0, "every booking stays inside the backing");
    }
}

/// @notice The same rule through the retire path: a closed venue that reads zero with its principal left behind is
/// retired owing what the books took on it, and no more than that
contract AYCMarkLossOwedRetireTest is Test {
    uint256 internal constant CAP = 4e6;
    uint256 internal constant FLOAT = 10e6;
    uint256 internal constant ESCROW = 90e6;
    // Rounding that the ERC-4626 venue may leave in the books.
    uint256 internal constant ROUNDING = 4;

    AdapterAssetMock internal asset;
    AycMarkOrderHarness internal core;
    WipeableVault internal vault;
    ERC4626Adapter internal adapter;

    function setUp() public {
        vm.warp(1_700_000_000);
        asset = new AdapterAssetMock();
        core = new AycMarkOrderHarness(IERC20(address(asset)));
        vault = new WipeableVault(IERC20(address(asset)));
        adapter = new ERC4626Adapter(address(core), address(asset), address(vault));
        asset.mint(address(core), FLOAT + ESCROW);
        core.listLight(address(adapter), CAP);
        core.deploy(address(adapter), CAP);
    }

    function _owed() internal view returns (uint256) {
        return core.writtenDownOf(address(adapter));
    }

    /// @dev The vault loses everything, a mark books it, the Curator closes the row and delists it
    function _wipeMarkCloseAndDelist() internal {
        vault.realizeTotalLoss();
        core.mark();
        core.closeVenue(address(adapter));
        core.delist(address(adapter));
    }

    function test_retire_theStoredAmountIsWhatTheMarkBookedAndNotThePrincipal() public {
        uint256 marked = core.markedOf(address(adapter));
        vault.realizeTotalLoss();
        core.mark();
        uint256 watermark = core.markedOf(address(adapter));
        uint256 owed = _owed();
        assertEq(owed, marked - watermark, "fixture: the mark booked the fall of the watermark");
        assertLe(watermark, core.roundingReserve(), "fixture: what is left is inside the rounding reserve");
        core.closeVenue(address(adapter));
        uint256 principal = adapter.principal();

        core.delist(address(adapter));

        assertTrue(core.retiredOf(address(adapter)));
        assertEq(core.writtenOffOf(address(adapter)), owed, "the removal stores the booked loss");
        assertLe(core.writtenOffOf(address(adapter)), principal);
        assertEq(_owed(), 0, "and clears the registry-side amount");
    }

    function test_retire_theRecoveryBooksTheClaimBackAtTheNextMark() public {
        _wipeMarkCloseAndDelist();
        uint256 owed = core.writtenOffOf(address(adapter));
        assertGt(owed, 0, "fixture: something is owed");
        asset.mint(address(vault), CAP);

        (uint256 redeemed, uint256 claimed) = core.recover(address(adapter));

        assertGt(redeemed, 0);
        assertEq(claimed, Math.min(redeemed, owed));
        assertEq(core.pendingGain(), claimed);
        uint256 y = core.mark();
        assertGt(y, 0, "the next mark books the claim back");
        assertLe(y, claimed);
        assertEq(y + core.pendingGain(), claimed);
        assertLe(core.residual(), ROUNDING, "inside the backing");
    }

    /// @dev The vault pays part of the loss through a payout, then loses everything again. The basis left in the adapter
    /// exceeds what the books still lack, and the retirement stores the smaller: the booked loss less the part the
    /// payout's gain booked back
    function test_retire_aVenueThatPaidPartOfItsLossOwesOnlyTheRestNotTheBasis() public {
        vault.realizeTotalLoss();
        core.mark();
        uint256 owedAfterTheMark = _owed();
        // The vault holds 1.2 times the basis, the most the adapter counts, and a payout takes 3 of it.
        asset.mint(address(vault), CAP * 6 / 5);
        core.payFromVenues(3e6);
        assertLt(_owed(), owedAfterTheMark, "fixture: the payout's gain lowered the owed amount");
        vault.realizeTotalLoss();
        core.mark();
        core.closeVenue(address(adapter));
        uint256 owed = _owed();
        uint256 principal = adapter.principal();
        assertGt(principal, owed, "fixture: the basis exceeds the owed amount");

        core.delist(address(adapter));

        assertEq(core.writtenOffOf(address(adapter)), owed, "the removal stores the owed amount");
        assertLt(core.writtenOffOf(address(adapter)), principal, "and not the basis");
    }

    /// @dev The vault gains past the basis and a mark books it, then the vault loses everything and a mark books that,
    /// so the venue owes more than its principal. The retirement stores the whole amount, not the basis
    function test_retire_aVenueThatOwesMoreThanItsBasisStoresTheWholeAmount() public {
        asset.mint(address(vault), CAP / 5);
        assertGt(core.mark(), 0, "fixture: the gain books, and the watermark passes the basis");
        assertGt(core.markedOf(address(adapter)), CAP, "fixture: the watermark is above the basis");
        vault.realizeTotalLoss();
        core.mark();
        core.closeVenue(address(adapter));
        uint256 owed = _owed();
        uint256 principal = adapter.principal();
        assertGt(owed, principal, "fixture: the venue owes more than its basis");

        core.delist(address(adapter));

        assertEq(core.writtenOffOf(address(adapter)), owed, "the removal stores the whole owed amount");
    }

    /// @dev Over the size of what the vault pays back, the claim is at most the booked loss and the book-back is too
    function test_fuzz_retire_theBookBackIsAtMostTheBookedLoss(uint256 paySeed) public {
        _wipeMarkCloseAndDelist();
        uint256 owed = core.writtenOffOf(address(adapter));
        uint256 paid = bound(paySeed, 0, 3 * CAP);
        asset.mint(address(vault), paid);

        (uint256 redeemed, uint256 claimed) = core.recover(address(adapter));

        assertLe(claimed, owed, "the claim is at most the booked loss");
        assertLe(claimed, redeemed, "and at most what came back");
        uint256 y = core.mark();
        assertLe(y, owed, "so is what the mark books back");
        assertLe(core.residual(), ROUNDING, "every booking stays inside the backing");
    }
}

/// @notice The same rule through the real keeper and core: a loss a mark books on a silent venue is carried through its
/// forced delist and recovered, and a raise that lowers the venue's mark adds to what it owes. Needs no RPC
contract AYCMarkLossOwedCoreTest is SilentVenueWriteDownBase {
    uint256 internal constant DEPOSIT = 20_000e6;

    function _setUpVenue() internal {
        _fillFloat(GENESIS_FLOAT);
        idA = _createCurrency("NGN", PROVISION);
        meta.deployIdle(address(venue), DEPOSIT);
    }

    function _owed() internal view returns (uint256) {
        return meta.writtenDown(address(venue));
    }

    function _escrow() internal view returns (uint256) {
        return meta.currency(idA).sU;
    }

    /// @dev The venue stops answering, one mark stamps the silence and the window passes
    function _silentAndWaited() internal {
        venue.scriptReads(GasScriptedVenue.Mode.Revert, 0);
        keeper.markYield();
        vm.warp(vm.getBlockTimestamp() + FREEZE_FLOOR);
    }

    function _answerAgain() internal {
        venue.scriptReads(GasScriptedVenue.Mode.Honest, 0);
    }

    /// @dev A venue the mark takes to zero while its principal stands, then silent: it is force-delisted owing what the
    /// mark booked, and the recovery books that back at the next mark
    function test_core_aMarkBookedLossIsRecoveredAfterAForcedDelist() public {
        _setUpVenue();
        uint256 floatBefore = meta.aU();
        venue.lose(DEPOSIT);
        keeper.markYield();
        assertEq(meta.aycMarked(address(venue)), 0, "fixture: the mark took the watermark to zero");
        assertEq(floatBefore - meta.aU(), DEPOSIT, "fixture: the float paid the loss");
        assertEq(_owed(), DEPOSIT, "the mark's loss is owed by the venue");
        _silentAndWaited();
        assertEq(meta.aycMarked(address(venue)), 0);

        meta.forceDelistAdapter(address(venue));
        assertEq(meta.writtenOff(address(venue)), DEPOSIT, "the removal stores the booked loss");

        _answerAgain();
        uint256 escrowBefore = _escrow();
        fundUSDC(address(venue), IERC20(Addresses.USDC).balanceOf(address(venue)) + DEPOSIT);
        (uint256 redeemed, uint256 claimed) = meta.recoverRetiredVenue(address(venue));
        assertEq(redeemed, DEPOSIT);
        assertEq(claimed, DEPOSIT, "the recovery claims the booked loss");
        assertEq(meta.pendingGain(), DEPOSIT, "into the pending gain only");
        assertEq(_escrow(), escrowBefore, "and credits nothing itself");

        uint256 y = keeper.markYield();
        assertApproxEqAbs(y, DEPOSIT, 1, "the next mark books it back");
        assertEq(meta.writtenOff(address(venue)), 0);
    }

    /// @dev A donation covers the loss, so the books take nothing and the venue owes nothing
    function test_core_aLossThatSlackAbsorbedIsNotOwed() public {
        _setUpVenue();
        _donate(DONATION);
        uint256 floatBefore = meta.aU();
        uint256 marked = meta.aycMarked(address(venue));
        venue.lose(DONATION);
        keeper.markYield();

        assertEq(meta.aU(), floatBefore, "the books took nothing");
        assertEq(meta.aycMarked(address(venue)), marked, "the watermark stays");
        assertEq(_owed(), 0, "so nothing is owed");
    }

    /// @dev A loss past the vault's claim escalates into the raise, which takes the rest off the venue's mark: the venue
    /// owes the whole fall of its mark, the part the vault's claim paid and the part the raise took
    function test_core_aRaiseThatLowersTheMarkAddsToWhatTheVenueOwes() public {
        _fixtureWithEveryStageFunded();
        _answerAgain();
        keeper.markYield();
        assertEq(_owed(), 0, "fixture: nothing is owed yet");
        uint256 marked = meta.aycMarked(address(venue));
        uint256 claim = _vaultClaim(_claim());
        uint256 loss = claim + 1_000e6;
        assertLt(loss, marked, "fixture: the venue keeps value after the loss");

        venue.lose(loss);
        keeper.markYield();

        uint256 fall = marked - meta.aycMarked(address(venue));
        assertGt(fall, claim, "the raise lowered the mark past what the vault's claim paid");
        assertEq(_owed(), fall, "the venue owes the whole fall of its mark");
    }
}
