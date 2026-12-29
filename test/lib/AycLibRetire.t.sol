// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Vm} from "@forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {Errors} from "src/utils/Errors.sol";
import {AycMarkOrderHarness} from "test/AYCMarkOrder.t.sol";
import {WipeableVault} from "test/utils/WipeableVault.sol";

/// @notice A closed venue that answers zero while its adapter still holds a basis is retired by its delisting: the
/// row leaves, nothing is swept, and the address can never be listed again
contract AycLibRetireTest is Test {
    uint256 internal constant DEAD_CAP = 10e6;
    uint256 internal constant LIVE_CAP = 90e6;
    // The error and the event are written as signatures, so that the suite compiles against the code before them.
    bytes4 internal constant VENUE_RETIRED = bytes4(keccak256("AYC__VenueRetired(address)"));
    bytes32 internal constant RETIRED_TOPIC = keccak256("AdapterRetired(address,uint256)");

    MockUSDC internal usdc;
    AycMarkOrderHarness internal metaVifi;
    WipeableVault internal deadVault;
    WipeableVault internal liveVault;
    ERC4626Adapter internal dead;
    ERC4626Adapter internal live;

    function setUp() public virtual {
        vm.warp(1_700_000_000);
        usdc = new MockUSDC();
        metaVifi = new AycMarkOrderHarness(IERC20(address(usdc)));
        deadVault = new WipeableVault(IERC20(address(usdc)));
        liveVault = new WipeableVault(IERC20(address(usdc)));
        dead = new ERC4626Adapter(address(metaVifi), address(usdc), address(deadVault));
        live = new ERC4626Adapter(address(metaVifi), address(usdc), address(liveVault));
        usdc.mint(address(metaVifi), 100e6);
        // The live venue is listed first, so a payout reaches it before the dead one.
        metaVifi.list(address(live), LIVE_CAP);
        metaVifi.list(address(dead), DEAD_CAP);
        metaVifi.deploy(address(live), 85e6);
        metaVifi.deploy(address(dead), DEAD_CAP);
        assertEq(metaVifi.roundingReserve(), 1, "two rounding venues carve one raw unit of reserve");
    }

    /// @dev Wipes the dead venue out and lets one mark book the loss
    function _kill() internal {
        deadVault.realizeTotalLoss();
        metaVifi.mark();
        assertEq(dead.valuationInUSDC(), 0, "the venue answers zero");
        assertGt(dead.principal(), 0, "its basis stays");
        assertLe(metaVifi.markedOf(address(dead)), metaVifi.roundingReserve(), "only reserve dust remains marked");
    }

    function _notEmpty(address venue, uint256 principal, uint256 watermark, uint256 value)
        internal
        pure
        returns (bytes memory)
    {
        return abi.encodeWithSelector(Errors.AYC__VenueNotEmpty.selector, venue, principal, watermark, value);
    }

    function test_delist_retiresAClosedDeadVenueAndKeepsItsBasis() public {
        _kill();
        metaVifi.closeVenue(address(dead));
        uint256 principal = dead.principal();
        uint256 shares = deadVault.balanceOf(address(dead));

        vm.recordLogs();
        metaVifi.delist(address(dead));
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(metaVifi.venueCount(), 1, "the row left the registry");
        assertFalse(metaVifi.listedOf(address(dead)));
        vm.expectRevert(abi.encodeWithSelector(VENUE_RETIRED, address(dead)));
        metaVifi.list(address(dead), DEAD_CAP); // retired: the adapter is refused for good
        assertEq(metaVifi.markedOf(address(dead)), 0, "the watermark is cleared");
        assertEq(dead.principal(), principal, "the basis stays in the adapter");
        assertEq(deadVault.balanceOf(address(dead)), shares, "and so do its shares");

        assertEq(logs.length, 2, "a delisting and a retirement, with no sweep event");
        assertEq(logs[0].emitter, address(metaVifi));
        assertEq(logs[0].topics[0], IAYCRegistry.AdapterDelisted.selector);
        assertEq(logs[1].emitter, address(metaVifi));
        assertEq(logs[1].topics[0], RETIRED_TOPIC);
        assertEq(address(uint160(uint256(logs[1].topics[1]))), address(dead));
        assertEq(abi.decode(logs[1].data, (uint256)), principal);
    }

    /// @dev A retired row hands back its rounding bound like an ordinary delisting, so a replacement venue's first
    /// deposit carves no new reserve and charges the float nothing
    function test_delist_aRetirementReleasesItsRoundingLiability() public {
        _kill();
        metaVifi.closeVenue(address(dead));
        uint256 liability = metaVifi.roundingLiability();
        uint256 bound = dead.valuationRoundingBound();
        assertGt(bound, 0, "not vacuous: the dead venue carries a rounding bound");

        metaVifi.delist(address(dead));
        assertEq(metaVifi.roundingLiability(), liability - bound, "the retired row's bound is released");

        WipeableVault replacementVault = new WipeableVault(IERC20(address(usdc)));
        ERC4626Adapter replacement = new ERC4626Adapter(address(metaVifi), address(usdc), address(replacementVault));
        usdc.mint(address(metaVifi), DEAD_CAP);
        metaVifi.list(address(replacement), DEAD_CAP);
        uint256 floatBefore = metaVifi.aU();
        uint256 reserveBefore = metaVifi.roundingReserve();
        metaVifi.deploy(address(replacement), DEAD_CAP);
        assertEq(metaVifi.roundingLiability(), liability, "the replacement takes the released bound");
        assertEq(metaVifi.roundingReserve(), reserveBefore, "no new reserve is carved");
        assertEq(metaVifi.aU(), floatBefore, "the float pays no friction for it");
    }

    function test_delist_anOpenDeadVenueIsStillRefused() public {
        _kill();
        vm.expectRevert(_notEmpty(address(dead), dead.principal(), metaVifi.markedOf(address(dead)), 0));
        metaVifi.delist(address(dead));
        assertEq(metaVifi.venueCount(), 2);
    }

    function test_delist_aClosedVenueThatStillHoldsValueIsRefused() public {
        metaVifi.closeVenue(address(dead));
        vm.expectRevert(_notEmpty(address(dead), DEAD_CAP, DEAD_CAP, DEAD_CAP));
        metaVifi.delist(address(dead));
        assertEq(metaVifi.venueCount(), 2);
    }

    /// @dev Pinned: when slack absorbs the loss, the mark leaves the whole watermark, and the delisting stays refused
    function test_delist_aWatermarkLeftByAbsorbedSlackStillBlocks() public {
        usdc.mint(address(metaVifi), 20e6); // backing above every booked claim
        deadVault.realizeTotalLoss();
        metaVifi.mark();
        assertEq(metaVifi.markedOf(address(dead)), DEAD_CAP, "no write-down: the slack absorbed the loss");
        metaVifi.closeVenue(address(dead));
        vm.expectRevert(_notEmpty(address(dead), DEAD_CAP, DEAD_CAP, 0));
        metaVifi.delist(address(dead));
        assertEq(metaVifi.venueCount(), 2);
    }

    /// @dev The watermark may equal the rounding reserve and may not exceed it
    function test_delist_theWatermarkBoundIsTheRoundingReserveInclusive() public {
        deadVault.realizeTotalLoss();
        metaVifi.closeVenue(address(dead));
        uint256 reserve = metaVifi.roundingReserve();
        uint256 principal = dead.principal();

        metaVifi.forceMarked(address(dead), reserve + 1);
        vm.expectRevert(_notEmpty(address(dead), principal, reserve + 1, 0));
        metaVifi.delist(address(dead));

        metaVifi.forceMarked(address(dead), reserve);
        metaVifi.delist(address(dead));
        assertEq(metaVifi.venueCount(), 1);
        assertEq(metaVifi.markedOf(address(dead)), 0, "the watermark is cleared");
    }

    /// @dev Pinned: a one raw unit gift to the dead vault makes it answer one, which blocks the retirement. A payout
    /// that the venue listed before it covers never reaches it. A payout that does reach it pulls it whole and cuts the
    /// basis to zero, and the ordinary delisting then applies
    function test_delist_aOneUnitGiftBlocksUntilAPayoutReachesTheVenue() public {
        _kill();
        metaVifi.closeVenue(address(dead));
        usdc.mint(address(deadVault), 1);
        assertEq(dead.valuationInUSDC(), 1);
        uint256 principal = dead.principal();
        vm.expectRevert(_notEmpty(address(dead), principal, metaVifi.markedOf(address(dead)), 1));
        metaVifi.delist(address(dead));

        metaVifi.pay(usdc.balanceOf(address(metaVifi)) + 1e6); // the live venue covers it
        assertEq(dead.principal(), principal, "no payout reached the dead venue");
        vm.expectRevert(_notEmpty(address(dead), principal, metaVifi.markedOf(address(dead)), 1));
        metaVifi.delist(address(dead));

        metaVifi.forceEscrow(100e6); // a claim large enough to need every venue
        metaVifi.pay(usdc.balanceOf(address(metaVifi)) + live.valuationInUSDC() + 1); // asks the dead venue for the last unit
        assertEq(dead.principal(), 0, "the full pull of the gift cut the basis");
        metaVifi.mark();
        metaVifi.delist(address(dead));
        assertEq(metaVifi.venueCount(), 1);
        metaVifi.list(address(dead), 0); // an ordinary delisting retires nothing
        assertEq(metaVifi.venueCount(), 2);
    }

    function test_list_aRetiredAddressIsRefusedAndBooksNoGain() public {
        _kill();
        metaVifi.closeVenue(address(dead));
        metaVifi.delist(address(dead));

        usdc.mint(address(deadVault), 50e6); // value appears in the vault of the retired adapter
        uint256 escrowBefore = metaVifi.escrow();
        vm.expectRevert(abi.encodeWithSelector(VENUE_RETIRED, address(dead)));
        metaVifi.list(address(dead), DEAD_CAP);
        assertEq(metaVifi.venueCount(), 1);
        assertEq(metaVifi.mark(), 0, "nothing books the vault's value");
        assertEq(metaVifi.escrow(), escrowBefore);
    }

    /// @dev An ordinary delisting sets no flag, so the address lists again, as the recovery of a failed sweep needs
    function test_list_anOrdinarilyDelistedAddressCanBeListedAgain() public {
        metaVifi.pay(usdc.balanceOf(address(metaVifi)) + live.valuationInUSDC()); // empties the live venue
        assertEq(live.principal(), 0);
        metaVifi.delist(address(live));
        metaVifi.list(address(live), 1e6);
        assertTrue(metaVifi.listedOf(address(live)));
    }
}

/// @notice The first limit of retiring a dead venue: USDC sent to the core before the mark that books the total loss
/// lifts the backing, the slack absorbs that much of the loss, and that much of the watermark stays, on top of the
/// rounding reserve. The venue retires only while the watermark that is left stays at or under the rounding reserve
abstract contract AycLibRetireGiftBound is Test {
    uint256 internal constant DEAD_CAP = 10e6;
    // The widest gift the stated bound covers, raw USDC units
    uint256 internal constant MAX_GIFT = 1_000_000;

    MockUSDC internal usdc;
    AycMarkOrderHarness internal metaVifi;
    WipeableVault internal deadVault;
    ERC4626Adapter internal dead;

    /// @dev The rounding reserve the core carves for the listed venues, raw USDC units
    function _expectedReserve() internal pure virtual returns (uint256);

    /// @dev Lists the venues and deploys into them, with the dead venue last
    function _listVenues() internal virtual;

    function setUp() public virtual {
        vm.warp(1_700_000_000);
        usdc = new MockUSDC();
        metaVifi = new AycMarkOrderHarness(IERC20(address(usdc)));
        deadVault = new WipeableVault(IERC20(address(usdc)));
        dead = new ERC4626Adapter(address(metaVifi), address(usdc), address(deadVault));
        usdc.mint(address(metaVifi), 100e6);
        _listVenues();
        assertEq(metaVifi.roundingReserve(), _expectedReserve(), "the reserve the listed venues carve");
    }

    /// @dev Whatever the gift, the slack absorbs that much of the loss, so the watermark left is the gift plus the
    /// reserve, and the retirement is refused exactly while that watermark passes the reserve. The gift stays with
    /// the float
    function test_fuzz_delist_aGiftBeforeTheTotalLossBlocksExactlyWhenItPassesTheRoundingReserve(uint256 giftSeed)
        public
    {
        uint256 gift = bound(giftSeed, 1, MAX_GIFT);
        uint256 idleBefore = usdc.balanceOf(address(metaVifi));
        usdc.mint(address(metaVifi), gift);
        deadVault.realizeTotalLoss();
        metaVifi.mark();

        uint256 reserve = metaVifi.roundingReserve();
        uint256 marked = metaVifi.markedOf(address(dead));
        uint256 principal = dead.principal();
        assertEq(dead.valuationInUSDC(), 0, "the venue answers zero");
        assertGt(principal, 0, "its basis stays");
        assertEq(marked, gift + reserve, "the watermark kept the gift and the unit the reserve took from the float");
        assertEq(usdc.balanceOf(address(metaVifi)), idleBefore + gift, "the sender's USDC stays with the float");

        metaVifi.closeVenue(address(dead));
        uint256 venuesBefore = metaVifi.venueCount();
        if (marked > reserve) {
            vm.expectRevert(
                abi.encodeWithSelector(Errors.AYC__VenueNotEmpty.selector, address(dead), principal, marked, 0)
            );
            metaVifi.delist(address(dead));
            assertEq(metaVifi.venueCount(), venuesBefore, "a gift above the reserve keeps the row");
            assertFalse(metaVifi.retiredOf(address(dead)));
        } else {
            metaVifi.delist(address(dead));
            assertEq(metaVifi.venueCount(), venuesBefore - 1, "a gift inside the reserve leaves the row retirable");
            assertTrue(metaVifi.retiredOf(address(dead)));
        }
    }

    /// @dev No gift leaves a watermark at the reserve, which retires, and the smallest gift, one raw unit, takes it one
    /// unit past the reserve, which blocks
    function test_delist_theSmallestGiftThatBlocksIsOneRawUnit() public {
        uint256 reserve = metaVifi.roundingReserve();
        uint256 snap = vm.snapshotState();

        deadVault.realizeTotalLoss();
        metaVifi.mark();
        assertEq(metaVifi.markedOf(address(dead)), reserve, "with no gift only the reserve stays");
        metaVifi.closeVenue(address(dead));
        metaVifi.delist(address(dead));
        assertTrue(metaVifi.retiredOf(address(dead)), "no gift retires");
        vm.revertToState(snap);

        usdc.mint(address(metaVifi), 1);
        deadVault.realizeTotalLoss();
        metaVifi.mark();
        assertEq(metaVifi.markedOf(address(dead)), reserve + 1, "one raw unit of gift takes the watermark past it");
        metaVifi.closeVenue(address(dead));
        vm.expectRevert(
            abi.encodeWithSelector(Errors.AYC__VenueNotEmpty.selector, address(dead), dead.principal(), reserve + 1, 0)
        );
        metaVifi.delist(address(dead));
    }
}

/// @notice One listed venue: the reserve is nothing, so one raw unit of gift blocks the retirement
contract AycLibRetireGiftOneVenueTest is AycLibRetireGiftBound {
    function _expectedReserve() internal pure override returns (uint256) {
        return 0;
    }

    function _listVenues() internal override {
        metaVifi.list(address(dead), DEAD_CAP);
        metaVifi.deploy(address(dead), DEAD_CAP);
    }
}

/// @notice Two listed venues: the reserve is one raw unit, so a gift of two blocks the retirement
contract AycLibRetireGiftTwoVenuesTest is AycLibRetireGiftBound {
    function _expectedReserve() internal pure override returns (uint256) {
        return 1;
    }

    function _listVenues() internal override {
        WipeableVault liveVault = new WipeableVault(IERC20(address(usdc)));
        ERC4626Adapter live = new ERC4626Adapter(address(metaVifi), address(usdc), address(liveVault));
        metaVifi.list(address(live), 90e6);
        metaVifi.list(address(dead), DEAD_CAP);
        metaVifi.deploy(address(live), 85e6);
        metaVifi.deploy(address(dead), DEAD_CAP);
    }
}

/// @notice A retirement checks a venue's watermark against the whole rounding reserve and lowers the reserve by
/// nothing. With no mark since a fall, each retirement can therefore leave up to the reserve of that fall unbooked.
/// A mark before the delistings books the fall first
contract AycLibRetireUnmarkedGapTest is Test {
    uint256 internal constant CAP = 10e6;
    uint256 internal constant MAX_VENUES = 4;

    MockUSDC internal usdc;
    AycMarkOrderHarness internal metaVifi;
    WipeableVault[MAX_VENUES] internal vaults;
    ERC4626Adapter[MAX_VENUES] internal adapters;

    function setUp() public {
        vm.warp(1_700_000_000);
        usdc = new MockUSDC();
        metaVifi = new AycMarkOrderHarness(IERC20(address(usdc)));
        usdc.mint(address(metaVifi), 100e6); // the harness books 100e6
        for (uint256 i = 0; i < MAX_VENUES; i++) {
            vaults[i] = new WipeableVault(IERC20(address(usdc)));
            adapters[i] = new ERC4626Adapter(address(metaVifi), address(usdc), address(vaults[i]));
        }
    }

    function _wipeCloseAndDelist(uint256 retired, bool markFirst) internal {
        for (uint256 i = 0; i < retired; i++) {
            vaults[i].realizeTotalLoss();
        }
        if (markFirst) metaVifi.mark();
        for (uint256 i = 0; i < retired; i++) {
            metaVifi.closeVenue(address(adapters[i]));
            metaVifi.delist(address(adapters[i]));
            assertTrue(metaVifi.retiredOf(address(adapters[i])));
        }
    }

    /// @dev Two to four venues hold positions small enough to retire. With the reserve intact, the gap after the
    /// unmarked retirements is what they lost past the reserve: at most one reserve per retirement, and at most one
    /// raw unit for two listed venues. A mark before the delistings leaves no gap
    function test_fuzz_delist_unmarkedRetirementsLeaveAtMostTheReserveEach(
        uint256 venueSeed,
        uint256 retiredSeed,
        uint256 sizeSeed
    ) public {
        uint256 venues = bound(venueSeed, 2, MAX_VENUES);
        uint256 reserve = venues - 1;
        uint256 retired = bound(retiredSeed, 1, venues);
        uint256 lost;
        for (uint256 i = 0; i < venues; i++) {
            uint256 size = bound(uint256(keccak256(abi.encode(sizeSeed, i))), 1, reserve);
            metaVifi.listLight(address(adapters[i]), CAP);
            metaVifi.deploy(address(adapters[i]), size);
            if (i < retired) lost += size;
        }
        assertEq(metaVifi.roundingReserve(), reserve, "one raw unit for each venue past the first");
        assertEq(metaVifi.residual(), 0);

        uint256 snap = vm.snapshotState();
        _wipeCloseAndDelist(retired, false);
        assertEq(metaVifi.roundingReserve(), reserve, "no retirement lowers the reserve");
        assertEq(metaVifi.residual(), lost > reserve ? lost - reserve : 0, "the reserve covers the first units lost");
        assertLe(metaVifi.residual(), retired * reserve, "at most one reserve per retirement");
        if (venues == 2) assertLe(metaVifi.residual(), 1, "two venues stay inside the one-unit dust");

        vm.revertToState(snap);
        _wipeCloseAndDelist(retired, true);
        assertEq(metaVifi.residual(), 0, "a mark first leaves no gap");
    }

    /// @dev The one-unit figure for two venues needs the reserve intact. Here the first venue loses one unit, a
    /// payout empties it and a mark clears its watermark against the reserve. Both venues then take one unit
    /// again, lose it and retire unmarked, which leaves one reserve for each retirement
    function test_delist_withTheReserveAlreadySpentTwoRetirementsLeaveOneUnitEach() public {
        metaVifi.listLight(address(adapters[0]), CAP);
        metaVifi.listLight(address(adapters[1]), CAP);
        metaVifi.deploy(address(adapters[0]), CAP);
        metaVifi.deploy(address(adapters[1]), 1);
        assertEq(metaVifi.roundingReserve(), 1);

        vm.prank(address(vaults[0]));
        usdc.transfer(address(0xdead), 1);
        metaVifi.payFromVenues(CAP - 1);
        assertEq(adapters[0].principal(), 0, "the payout emptied the first venue");
        assertEq(metaVifi.markedOf(address(adapters[0])), 1, "which leaves the lost unit in its watermark");
        metaVifi.mark();
        assertEq(metaVifi.markedOf(address(adapters[0])), 0, "the reserve covers it");
        metaVifi.deploy(address(adapters[0]), 1);
        assertEq(metaVifi.residual(), 0);

        uint256 snap = vm.snapshotState();
        _wipeCloseAndDelist(2, false);
        assertEq(metaVifi.residual(), 2, "past the one-unit dust: one reserve per retirement");

        vm.revertToState(snap);
        _wipeCloseAndDelist(2, true);
        assertEq(metaVifi.residual(), 0, "a mark first leaves no gap");
    }

    /// @dev The one-unit figure for two venues also needs that no third venue was ever funded beside them. The
    /// reserve a third one raises stays after it is delisted, so two venues can then retire with two units each
    function test_delist_theReserveAThirdFundedVenueRaisedStaysAfterItLeaves() public {
        metaVifi.listLight(address(adapters[2]), CAP); // listed first, so a payout empties it first
        metaVifi.listLight(address(adapters[0]), CAP);
        metaVifi.listLight(address(adapters[1]), CAP);
        metaVifi.deploy(address(adapters[2]), 1);
        metaVifi.deploy(address(adapters[0]), 2);
        metaVifi.deploy(address(adapters[1]), 2);
        metaVifi.payFromVenues(1);
        metaVifi.delist(address(adapters[2]));
        assertEq(metaVifi.venueCount(), 2);
        assertEq(metaVifi.roundingReserve(), 2, "the reserve is not lowered");

        uint256 snap = vm.snapshotState();
        _wipeCloseAndDelist(2, false);
        assertEq(metaVifi.residual(), 2, "four units lost, two covered by the reserve");

        vm.revertToState(snap);
        _wipeCloseAndDelist(2, true);
        assertEq(metaVifi.residual(), 0, "a mark first leaves no gap");
    }
}
