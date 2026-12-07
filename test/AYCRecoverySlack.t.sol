// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {AycMarkOrderHarness} from "test/AYCMarkOrder.t.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";

/// @notice What a write-down, a payout, a removal and a recovery do to the ledger: a loss the books took is final, so
/// nothing records it as owed, and what a removed venue later pays out lands in the core as slack
/// @dev The core is the library harness over two venues. The first venue goes stale, which a mark stamps and a
/// write-down accepts, and it still pays a pull. The second venue holds the rest of the books, so the backing stays
/// above the claims unless a test silences it or makes it lose
contract AYCRecoverySlackTest is Test {
    uint256 internal constant FIRST_IN = 5e6;
    uint256 internal constant SECOND_IN = 95e6;
    uint256 internal constant WINDOW = 7 days;
    uint256 internal constant MAX_AGE = 21 days;
    uint256 internal constant START = 1_700_000_000;

    event AdapterRecovered(address indexed adapter, uint256 redeemed);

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
    /// down to zero. The vault's float takes the fall
    function _writeDownFirst() internal {
        first.setPriceUpdatedAt(vm.getBlockTimestamp() - MAX_AGE - 1);
        core.mark();
        vm.warp(vm.getBlockTimestamp() + WINDOW);
        core.writeDown(address(first), 0);
        assertEq(core.markedOf(address(first)), 0, "fixture: the watermark is zero");
        assertEq(core.aU(), 10e6 - FIRST_IN, "fixture: the float took the fall");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 What the books no longer record            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Neither the write-down, nor the removal, nor the recovery writes an owed amount
    function test_writeDown_recordsNoOwedAmountAtAnyStep() public {
        _writeDownFirst();
        assertEq(core.writtenDownOf(address(first)), 0, "the write-down records nothing");

        core.forceDelist(address(first));
        assertTrue(core.retiredOf(address(first)));
        assertEq(core.writtenDownOf(address(first)), 0);
        assertEq(core.writtenOffOf(address(first)), 0, "the removal stores nothing");

        core.recover(address(first));
        assertEq(core.writtenOffOf(address(first)), 0, "and the recovery has nothing to spend");
    }

    /// @dev A payout from the written-down venue carries the value above the zero watermark into the pending gain, the
    /// next mark books it, and no owed amount moves
    function test_payout_aWrittenDownVenueCarriesTheValueAboveTheWatermarkIntoThePendingGain() public {
        _writeDownFirst();
        uint256 paid = 2e6;
        core.pay(paid);
        assertEq(core.pendingGain(), paid, "the payout carries the value above the zero watermark");
        assertEq(core.writtenDownOf(address(first)), 0, "and records nothing");

        assertEq(core.mark(), paid, "the mark books it");
        assertEq(core.pendingGain(), 0);
        assertEq(core.writtenDownOf(address(first)), 0);
    }

    /// @dev A venue written down to a value above zero, then paid above that value: only the part of the pull above
    /// the lowered watermark is a gain, so only that part is carried into the pending gain
    function test_payout_aPartialWriteDownCarriesOnlyTheGainAboveTheLoweredWatermark() public {
        first.setPriceUpdatedAt(vm.getBlockTimestamp() - MAX_AGE - 1);
        core.mark();
        vm.warp(vm.getBlockTimestamp() + WINDOW);
        uint256 w = 2e6;
        core.writeDown(address(first), w);
        assertEq(core.markedOf(address(first)), w, "fixture: written down from 5 to 2");

        uint256 pull = 4e6;
        core.pay(pull);

        assertEq(core.pendingGain(), pull - w, "the pull above the lowered watermark is carried");
        assertEq(core.writtenDownOf(address(first)), 0, "and no owed amount moves");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The recovery and the slack               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A recovery moves the venue's USDC into the core and changes no claim: the float, the escrow and the
    /// pending gain stay, and a mark books nothing
    function test_recover_redeemsTheUSDCAsSlackAndChangesNoClaim() public {
        _writeDownFirst();
        core.forceDelist(address(first));
        uint256 floatBefore = core.aU();
        uint256 escrowBefore = core.escrow();
        uint256 pendingBefore = core.pendingGain();
        uint256 idleBefore = core.idle();

        vm.expectEmit(true, false, false, true, address(core));
        emit AdapterRecovered(address(first), FIRST_IN);
        uint256 redeemed = core.recover(address(first));

        assertEq(redeemed, FIRST_IN, "the adapter paid");
        assertEq(core.idle(), idleBefore + FIRST_IN, "the USDC is idle in the core");
        assertEq(core.aU(), floatBefore, "the float did not move");
        assertEq(core.escrow(), escrowBefore, "the recovery credited nothing");
        assertEq(core.pendingGain(), pendingBefore, "and carried nothing to the pending gain");
        assertEq(core.residual(), 0, "the books stay inside the backing");

        assertEq(core.mark(), 0, "no mark books it");
        assertEq(core.escrow(), escrowBefore);

        assertEq(core.recover(address(first)), 0, "a second recovery finds nothing");
    }

    /// @dev The recovered USDC is backing outside the books, so a loss on the other venue that would have cost the
    /// float costs it nothing. Without the recovery the float pays the same loss
    function test_recover_slackAbsorbsALaterLossThatTheFloatWouldOtherwisePay() public {
        _writeDownFirst();
        uint256 loss = 2e6;
        uint256 floatBefore = core.aU();
        uint256 snapshot = vm.snapshotState();

        second.lose(loss);
        assertEq(core.mark(), 0);
        assertEq(core.aU(), floatBefore - loss, "control: without a recovery the float pays the loss");

        vm.revertToState(snapshot);
        core.forceDelist(address(first));
        core.recover(address(first));
        second.lose(loss);
        assertEq(core.mark(), 0);
        assertEq(core.aU(), floatBefore, "with the recovered slack the loss costs the float nothing");
    }

    /// @dev A payout above a venue's watermark waits in the pending gain while the backing has no slack. The recovered
    /// USDC gives the next mark the slack, so the carried gain books
    function test_recover_slackLetsAPendingGainBook() public {
        _writeDownFirst();
        uint256 paid = 2e6;
        core.pay(paid);
        assertEq(core.pendingGain(), paid);
        // The second venue's fall uses up the slack the payout left, so the carried gain has nothing to book against.
        second.lose(paid);
        assertEq(core.mark(), 0, "no slack, so the carried gain waits");
        assertEq(core.pendingGain(), paid);

        core.forceDelist(address(first));
        uint256 escrowBefore = core.escrow();
        uint256 redeemed = core.recover(address(first));
        assertEq(redeemed, FIRST_IN - paid, "what the venue still held");

        assertEq(core.mark(), paid, "the recovered slack lets the carried gain book");
        assertEq(core.escrow(), escrowBefore + paid);
        assertEq(core.pendingGain(), 0);
    }

    /// @dev The adapter holds more than the value the core counts for it, so the recovery returns the whole balance:
    /// the sweep runs once the position is out, and none of it is booked
    function test_recover_returnsValueAboveThePrincipalAndBooksNone() public {
        _writeDownFirst();
        core.forceDelist(address(first));
        uint256 donation = 3e6;
        asset.mint(address(first), donation);
        uint256 escrowBefore = core.escrow();

        vm.expectEmit(true, false, false, true, address(core));
        emit AdapterRecovered(address(first), FIRST_IN + donation);
        uint256 redeemed = core.recover(address(first));

        assertEq(redeemed, FIRST_IN + donation, "the recovery returns value above the principal");
        assertEq(asset.balanceOf(address(first)), 0, "and nothing is left in the adapter");
        assertEq(core.pendingGain(), 0, "no claim is pending");
        assertEq(core.mark(), 0, "no mark books any of it");
        assertEq(core.escrow(), escrowBefore);
    }

    /// forge-config: default.fuzz.runs = 256
    /// forge-config: pr.fuzz.runs = 256
    /// forge-config: ci.fuzz.runs = 256
    /// forge-config: nightly.fuzz.runs = 256
    /// @dev Over any payout, any donation and a silent second venue at the recovery, the recovery moves no claim and no
    /// pending gain, the idle USDC grows by what it returns, and a mark after it books only what was carried before
    function test_fuzz_aRecoveryMovesNoClaimAndNoPendingGain(uint256 paySeed, uint256 donationSeed, bool secondSilent)
        public
    {
        _writeDownFirst();
        // A payout that empties the venue makes it read a trusted zero, which clears its silence, so it pays less.
        uint256 paid = bound(paySeed, 0, FIRST_IN - 1);
        uint256 donation = bound(donationSeed, 0, 3e6);
        if (paid != 0) core.pay(paid);
        core.mark();
        core.forceDelist(address(first));
        asset.mint(address(first), donation);
        if (secondSilent) second.setUnreadable(true);

        uint256 floatBefore = core.aU();
        uint256 escrowBefore = core.escrow();
        uint256 pendingBefore = core.pendingGain();
        uint256 idleBefore = core.idle();
        uint256 redeemed = core.recover(address(first));

        assertEq(core.idle(), idleBefore + redeemed, "the USDC is idle in the core");
        assertEq(core.aU(), floatBefore, "the float did not move");
        assertEq(core.escrow(), escrowBefore, "no claim moved");
        assertEq(core.pendingGain(), pendingBefore, "the pending gain did not move");
        assertEq(core.writtenOffOf(address(first)), 0, "nothing is recorded");
        assertEq(core.residual(), 0, "the books stay inside the backing");

        second.setUnreadable(false);
        assertEq(core.mark(), pendingBefore, "only a gain carried before the recovery books");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    What a removal stores                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A venue whose watermark carried booked gain is written down by more than its principal and then retired.
    /// Nothing is stored for it, and what it later pays is slack
    function test_retire_aWrittenDownVenueIsRetiredWithNothingStoredAndItsPayoutIsSlack() public {
        uint256 gain = FIRST_IN / 10;
        asset.mint(address(first), gain);
        assertEq(core.mark(), gain, "fixture: the gain books, so the watermark is above the principal");
        first.setPriceUpdatedAt(vm.getBlockTimestamp() - MAX_AGE - 1);
        core.mark();
        vm.warp(vm.getBlockTimestamp() + WINDOW);
        core.writeDown(address(first), 0);
        first.setPriceUpdatedAt(vm.getBlockTimestamp());

        first.lose(FIRST_IN + gain);
        core.closeVenue(address(first));
        core.delist(address(first));

        assertTrue(core.retiredOf(address(first)));
        assertEq(core.writtenOffOf(address(first)), 0, "nothing is stored");

        uint256 escrowBefore = core.escrow();
        asset.mint(address(first), FIRST_IN + gain);
        assertEq(core.recover(address(first)), FIRST_IN + gain, "the adapter pays what it holds");
        assertEq(core.pendingGain(), 0);
        assertEq(core.escrow(), escrowBefore, "and nothing is booked");
    }

    /// @dev The venue's principal is gone and its value reads zero, so the ordinary delisting applies and the venue is
    /// not retired
    function test_delist_anOrdinaryDelistingDoesNotRetire() public {
        _writeDownFirst();
        first.lose(2e6);
        core.pay(3e6);
        assertEq(first.principal(), 0, "fixture: the payout emptied the position");

        core.delist(address(first));

        assertFalse(core.retiredOf(address(first)), "no basis, so the venue is not retired");
        assertEq(core.writtenOffOf(address(first)), 0, "and nothing is stored");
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
