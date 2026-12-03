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
    AycMarkOrderHarness internal core;
    WipeableVault internal deadVault;
    WipeableVault internal liveVault;
    ERC4626Adapter internal dead;
    ERC4626Adapter internal live;

    function setUp() public virtual {
        vm.warp(1_700_000_000);
        usdc = new MockUSDC();
        core = new AycMarkOrderHarness(IERC20(address(usdc)));
        deadVault = new WipeableVault(IERC20(address(usdc)));
        liveVault = new WipeableVault(IERC20(address(usdc)));
        dead = new ERC4626Adapter(address(core), address(usdc), address(deadVault));
        live = new ERC4626Adapter(address(core), address(usdc), address(liveVault));
        usdc.mint(address(core), 100e6);
        // The live venue is listed first, so a payout reaches it before the dead one.
        core.list(address(live), LIVE_CAP);
        core.list(address(dead), DEAD_CAP);
        core.deploy(address(live), 85e6);
        core.deploy(address(dead), DEAD_CAP);
        assertEq(core.roundingReserve(), 1, "two rounding venues carve one raw unit of reserve");
    }

    /// @dev Wipes the dead venue out and lets one mark book the loss
    function _kill() internal {
        deadVault.realizeTotalLoss();
        core.mark();
        assertEq(dead.valuationInUSDC(), 0, "the venue answers zero");
        assertGt(dead.principal(), 0, "its basis stays");
        assertLe(core.markedOf(address(dead)), core.roundingReserve(), "only reserve dust remains marked");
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
        core.closeVenue(address(dead));
        uint256 principal = dead.principal();
        uint256 shares = deadVault.balanceOf(address(dead));

        vm.recordLogs();
        core.delist(address(dead));
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(core.venueCount(), 1, "the row left the registry");
        assertFalse(core.listedOf(address(dead)));
        vm.expectRevert(abi.encodeWithSelector(VENUE_RETIRED, address(dead)));
        core.list(address(dead), DEAD_CAP); // retired: the adapter is refused for good
        assertEq(core.markedOf(address(dead)), 0, "the watermark is cleared");
        assertEq(dead.principal(), principal, "the basis stays in the adapter");
        assertEq(deadVault.balanceOf(address(dead)), shares, "and so do its shares");

        assertEq(logs.length, 2, "a delisting and a retirement, with no sweep event");
        assertEq(logs[0].emitter, address(core));
        assertEq(logs[0].topics[0], IAYCRegistry.AdapterDelisted.selector);
        assertEq(logs[1].emitter, address(core));
        assertEq(logs[1].topics[0], RETIRED_TOPIC);
        assertEq(address(uint160(uint256(logs[1].topics[1]))), address(dead));
        assertEq(abi.decode(logs[1].data, (uint256)), principal);
    }

    /// @dev A retired row hands back its rounding bound like an ordinary delisting, so a replacement venue's first
    /// deposit carves no new reserve and charges the float nothing
    function test_delist_aRetirementReleasesItsRoundingLiability() public {
        _kill();
        core.closeVenue(address(dead));
        uint256 liability = core.roundingLiability();
        uint256 bound = dead.valuationRoundingBound();
        assertGt(bound, 0, "not vacuous: the dead venue carries a rounding bound");

        core.delist(address(dead));
        assertEq(core.roundingLiability(), liability - bound, "the retired row's bound is released");

        WipeableVault replacementVault = new WipeableVault(IERC20(address(usdc)));
        ERC4626Adapter replacement = new ERC4626Adapter(address(core), address(usdc), address(replacementVault));
        usdc.mint(address(core), DEAD_CAP);
        core.list(address(replacement), DEAD_CAP);
        uint256 floatBefore = core.aU();
        uint256 reserveBefore = core.roundingReserve();
        core.deploy(address(replacement), DEAD_CAP);
        assertEq(core.roundingLiability(), liability, "the replacement takes the released bound");
        assertEq(core.roundingReserve(), reserveBefore, "no new reserve is carved");
        assertEq(core.aU(), floatBefore, "the float pays no friction for it");
    }

    function test_delist_anOpenDeadVenueIsStillRefused() public {
        _kill();
        vm.expectRevert(_notEmpty(address(dead), dead.principal(), core.markedOf(address(dead)), 0));
        core.delist(address(dead));
        assertEq(core.venueCount(), 2);
    }

    function test_delist_aClosedVenueThatStillHoldsValueIsRefused() public {
        core.closeVenue(address(dead));
        vm.expectRevert(_notEmpty(address(dead), DEAD_CAP, DEAD_CAP, DEAD_CAP));
        core.delist(address(dead));
        assertEq(core.venueCount(), 2);
    }

    /// @dev Pinned: when slack absorbs the loss, the mark leaves the whole watermark, and the delisting stays refused
    function test_delist_aWatermarkLeftByAbsorbedSlackStillBlocks() public {
        usdc.mint(address(core), 20e6); // backing above every booked claim
        deadVault.realizeTotalLoss();
        core.mark();
        assertEq(core.markedOf(address(dead)), DEAD_CAP, "no write-down: the slack absorbed the loss");
        core.closeVenue(address(dead));
        vm.expectRevert(_notEmpty(address(dead), DEAD_CAP, DEAD_CAP, 0));
        core.delist(address(dead));
        assertEq(core.venueCount(), 2);
    }

    /// @dev The watermark may equal the rounding reserve and may not exceed it
    function test_delist_theWatermarkBoundIsTheRoundingReserveInclusive() public {
        deadVault.realizeTotalLoss();
        core.closeVenue(address(dead));
        uint256 reserve = core.roundingReserve();
        uint256 principal = dead.principal();

        core.forceMarked(address(dead), reserve + 1);
        vm.expectRevert(_notEmpty(address(dead), principal, reserve + 1, 0));
        core.delist(address(dead));

        core.forceMarked(address(dead), reserve);
        core.delist(address(dead));
        assertEq(core.venueCount(), 1);
        assertEq(core.markedOf(address(dead)), 0, "the watermark is cleared");
    }

    /// @dev Pinned: a one raw unit gift to the dead vault makes it answer one, which blocks the retirement. A payout
    /// that the venue listed before it covers never reaches it. A payout that does reach it pulls it whole and cuts the
    /// basis to zero, and the ordinary delisting then applies
    function test_delist_aOneUnitGiftBlocksUntilAPayoutReachesTheVenue() public {
        _kill();
        core.closeVenue(address(dead));
        usdc.mint(address(deadVault), 1);
        assertEq(dead.valuationInUSDC(), 1);
        uint256 principal = dead.principal();
        vm.expectRevert(_notEmpty(address(dead), principal, core.markedOf(address(dead)), 1));
        core.delist(address(dead));

        core.pay(usdc.balanceOf(address(core)) + 1e6); // the live venue covers it
        assertEq(dead.principal(), principal, "no payout reached the dead venue");
        vm.expectRevert(_notEmpty(address(dead), principal, core.markedOf(address(dead)), 1));
        core.delist(address(dead));

        core.forceEscrow(100e6); // a claim large enough to need every venue
        core.pay(usdc.balanceOf(address(core)) + live.valuationInUSDC() + 1); // asks the dead venue for the last unit
        assertEq(dead.principal(), 0, "the full pull of the gift cut the basis");
        core.mark();
        core.delist(address(dead));
        assertEq(core.venueCount(), 1);
        core.list(address(dead), 0); // an ordinary delisting retires nothing
        assertEq(core.venueCount(), 2);
    }

    function test_list_aRetiredAddressIsRefusedAndBooksNoGain() public {
        _kill();
        core.closeVenue(address(dead));
        core.delist(address(dead));

        usdc.mint(address(deadVault), 50e6); // value appears in the vault of the retired adapter
        uint256 escrowBefore = core.escrow();
        vm.expectRevert(abi.encodeWithSelector(VENUE_RETIRED, address(dead)));
        core.list(address(dead), DEAD_CAP);
        assertEq(core.venueCount(), 1);
        assertEq(core.mark(), 0, "nothing books the vault's value");
        assertEq(core.escrow(), escrowBefore);
    }

    /// @dev An ordinary delisting sets no flag, so the address lists again, as the recovery of a failed sweep needs
    function test_list_anOrdinarilyDelistedAddressCanBeListedAgain() public {
        core.pay(usdc.balanceOf(address(core)) + live.valuationInUSDC()); // empties the live venue
        assertEq(live.principal(), 0);
        core.delist(address(live));
        core.list(address(live), 1e6);
        assertTrue(core.listedOf(address(live)));
    }
}
