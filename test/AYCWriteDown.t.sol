// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {AycLib} from "src/lib/AycLib.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";

/// @notice The doors this suite drives, written as an interface so that the suite compiles against the code
/// before them
interface IWriteDownDoors {
    function writeDown(address venue, uint256 w, bytes32 evidence) external;
    function writtenDown(address venue) external view returns (uint256);
}

/// @notice The real core, with no currency, over silent venues: the Curator's write-down of a silent venue. The
/// test contract is the keeper and the vault, so the keeper door is called directly; the Curator's delay and the
/// Guardian's cancel are driven in `test/SilentVenueWriteDown.t.sol`, which has the real keeper and a lock
contract AYCWriteDownTest is Test {
    event AdapterWrittenDown(address indexed adapter, uint256 w, uint256 lossBooked, bytes32 evidence);

    uint256 internal constant FLOAT = 1_000e6;
    uint256 internal constant DEPOSIT = 400e6;
    uint256 internal constant SECOND_DEPOSIT = 50e6;
    uint256 internal constant FREEZE = 7 days;
    // How long before its freeze window ends a write-down is admitted.
    uint256 internal constant WRITE_DOWN_LEAD = 1 days;
    bytes32 internal constant EVIDENCE = keccak256("post-mortem");
    // The new errors are written as signatures, so that the suite compiles against the code before them.
    bytes4 internal constant ABOVE_WATERMARK =
        bytes4(keccak256("AYC__WriteDownAboveWatermark(address,uint256,uint256)"));
    bytes4 internal constant NOT_BELOW_WATERMARK =
        bytes4(keccak256("AYC__WriteDownNotBelowWatermark(address,uint256,uint256)"));
    bytes4 internal constant NOT_SILENT = bytes4(keccak256("AYC__VenueNotSilent(address)"));
    bytes4 internal constant SILENCE_NOT_MARKED = bytes4(keccak256("AYC__SilenceNotMarked(address)"));
    bytes4 internal constant FREEZE_NOT_OVER = bytes4(keccak256("AYC__FreezeNotOver(address,uint256)"));

    MockUSDC internal usdc;
    MetaVifi internal core;
    IWriteDownDoors internal doors;
    FaultyAYCAdapter internal venue;
    FaultyAYCAdapter internal second;

    function setUp() public virtual {
        vm.warp(1_700_000_000);
        usdc = new MockUSDC();
        VifiGovernance governance = new VifiGovernance(
            VifiGovernance.Appointment({
                admin: address(this),
                owner: address(this),
                curator: address(this),
                allocator: address(this),
                guardian: address(this)
            }),
            VifiGovernance.Delays({curator: 0, grant: 0}),
            1 days
        );
        core = new MetaVifi(
            address(usdc),
            address(this),
            1.5e18,
            address(governance),
            7 days,
            1 days,
            2_500,
            MetaVifi.TerminationParams({
                thetaMinFloor: 0.01e18,
                thetaMinCeiling: 0.5e18,
                graceWindow: 7 days,
                graceWindowFloor: 1 days,
                graceWindowCeiling: 30 days
            }),
            DataTypes.RampParams({initialBps: 500, stepBps: 500, ceilingBps: 4_000, window: 7 days})
        );
        governance.bindMetaVifi(address(core));
        core.setVault(address(this));
        core.setKeeper(address(this));
        doors = IWriteDownDoors(address(core));

        usdc.mint(address(this), FLOAT);
        usdc.approve(address(core), FLOAT);
        core.putFloat(FLOAT);

        venue = new FaultyAYCAdapter(address(core), address(usdc));
        second = new FaultyAYCAdapter(address(core), address(usdc));
        core.listAdapter(address(venue), _params(DEPOSIT));
        core.deployIdle(address(venue), DEPOSIT);
    }

    function _params(uint256 cap) internal pure returns (DataTypes.AdmissionParams memory) {
        return DataTypes.AdmissionParams(cap, 2_000, 21 days, FREEZE, TEST_READ_GAS, TEST_WRITE_GAS);
    }

    /// @dev The venue stops answering and a mark stamps the silence
    function _silence() internal {
        venue.setUnreadable(true);
        core.markYield();
    }

    /// @dev A silence whose freeze window has just ended
    function _silentPastTheWindow() internal {
        _silence();
        vm.warp(vm.getBlockTimestamp() + FREEZE);
    }

    /// @dev Unrecognized gain, arriving as a bare transfer to the core
    function _donate(uint256 amount) internal {
        usdc.mint(address(core), amount);
    }

    function _listSecond() internal {
        core.listAdapter(address(second), _params(SECOND_DEPOSIT));
        core.deployIdle(address(second), SECOND_DEPOSIT);
    }

    function _total() internal view returns (uint256 total) {
        (total,,) = core.aycStatus();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Revert paths                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_writeDown_revertsForAVenueThatIsNotListed() public {
        _silentPastTheWindow();
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NotListed.selector, address(second)));
        doors.writeDown(address(second), 0, EVIDENCE);
    }

    function test_writeDown_revertsAboveTheWatermark() public {
        _silentPastTheWindow();
        vm.expectRevert(abi.encodeWithSelector(ABOVE_WATERMARK, address(venue), DEPOSIT + 1, DEPOSIT));
        doors.writeDown(address(venue), DEPOSIT + 1, EVIDENCE);
        doors.writeDown(address(venue), DEPOSIT - 1, EVIDENCE);
    }

    /// @dev A write-down to the watermark itself is no write-down: it would stamp nothing and spend the
    /// Curator's operation
    function test_writeDown_revertsAtTheWatermark() public {
        _silentPastTheWindow();
        vm.expectRevert(abi.encodeWithSelector(NOT_BELOW_WATERMARK, address(venue), DEPOSIT, DEPOSIT));
        doors.writeDown(address(venue), DEPOSIT, EVIDENCE);

        doors.writeDown(address(venue), 0, EVIDENCE);
        vm.expectRevert(abi.encodeWithSelector(NOT_BELOW_WATERMARK, address(venue), 0, 0));
        doors.writeDown(address(venue), 0, EVIDENCE);
    }

    function test_writeDown_revertsForAVenueWhoseReadIsTrusted() public {
        _silentPastTheWindow();
        venue.setUnreadable(false);
        vm.expectRevert(abi.encodeWithSelector(NOT_SILENT, address(venue)));
        doors.writeDown(address(venue), 0, EVIDENCE);
    }

    function test_writeDown_revertsForAVenueThatNeverWentSilent() public {
        vm.expectRevert(abi.encodeWithSelector(SILENCE_NOT_MARKED, address(venue)));
        doors.writeDown(address(venue), 0, EVIDENCE);
    }

    /// @dev A silence that no mark has seen has no stamp, so the freeze has not started
    function test_writeDown_revertsWhileNoMarkHasSeenTheSilence() public {
        venue.setUnreadable(true);
        vm.warp(vm.getBlockTimestamp() + FREEZE);
        vm.expectRevert(abi.encodeWithSelector(SILENCE_NOT_MARKED, address(venue)));
        doors.writeDown(address(venue), 0, EVIDENCE);
    }

    function test_writeDown_revertsBeforeTheLeadAndRunsAtItsFirstSecond() public {
        _silence();
        uint256 stamp = vm.getBlockTimestamp();
        uint256 opensAt = stamp + FREEZE - WRITE_DOWN_LEAD;
        vm.warp(opensAt - 1);
        vm.expectRevert(abi.encodeWithSelector(FREEZE_NOT_OVER, address(venue), opensAt));
        doors.writeDown(address(venue), 0, EVIDENCE);

        vm.warp(opensAt);
        doors.writeDown(address(venue), 0, EVIDENCE);
        assertEq(core.aycMarked(address(venue)), 0);
    }

    /// @dev A price older than the venue's maximum age is silence too
    function test_writeDown_acceptsAStaleVenue() public {
        venue.setPriceUpdatedAt(vm.getBlockTimestamp() - 21 days - 1);
        core.markYield();
        vm.warp(vm.getBlockTimestamp() + FREEZE);
        doors.writeDown(address(venue), DEPOSIT / 2, EVIDENCE);
        assertEq(core.aycMarked(address(venue)), DEPOSIT / 2);
    }

    function test_writeDown_isKeeperOnly() public {
        _silentPastTheWindow();
        vm.prank(makeAddr("stranger"));
        vm.expectRevert(MetaVifi.NotKeeper.selector);
        doors.writeDown(address(venue), 0, EVIDENCE);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  What the write-down books                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev With no slack the fall comes out of the unreserved float, and the books stay on their bound
    function test_writeDown_booksTheFallAgainstTheFloat() public {
        _silentPastTheWindow();
        uint256 floatBefore = core.aU();
        uint256 idle = usdc.balanceOf(address(core));
        uint256 w = DEPOSIT / 4;
        uint256 fall = DEPOSIT - w;

        vm.expectEmit(true, false, false, true, address(core));
        emit AdapterWrittenDown(address(venue), w, fall, EVIDENCE);
        doors.writeDown(address(venue), w, EVIDENCE);

        assertEq(core.aU(), floatBefore - fall, "the float took the whole fall");
        assertEq(core.aycMarked(address(venue)), w, "the watermark is w");
        assertEq(doors.writtenDown(address(venue)), fall, "the fall is outstanding");
        assertEq(usdc.balanceOf(address(core)), idle, "no token moved");
        assertLe(core.aU(), usdc.balanceOf(address(core)) + _total(), "M_U stays inside the backing");
    }

    /// @dev Slack absorbs the fall and books nothing, yet the watermark still moves
    function test_writeDown_slackThatCoversTheFallBooksNothingAndTheWatermarkStillMoves() public {
        _silentPastTheWindow();
        _donate(DEPOSIT);
        uint256 floatBefore = core.aU();

        vm.expectEmit(true, false, false, true, address(core));
        emit AdapterWrittenDown(address(venue), 0, 0, EVIDENCE);
        doors.writeDown(address(venue), 0, EVIDENCE);

        assertEq(core.aU(), floatBefore, "nothing was booked");
        assertEq(core.aycMarked(address(venue)), 0, "the watermark is w even so");
        assertEq(doors.writtenDown(address(venue)), DEPOSIT, "and the fall is outstanding");
    }

    /// @dev Slack first, then the float: the order of the mark's loss branch
    function test_writeDown_slackAbsorbsFirstAndTheFloatTakesTheRest() public {
        _silentPastTheWindow();
        uint256 slack = 100e6;
        _donate(slack);
        uint256 floatBefore = core.aU();
        uint256 w = 150e6;
        uint256 fall = DEPOSIT - w;

        vm.expectEmit(true, false, false, true, address(core));
        emit AdapterWrittenDown(address(venue), w, fall - slack, EVIDENCE);
        doors.writeDown(address(venue), w, EVIDENCE);

        assertEq(core.aU(), floatBefore - (fall - slack), "the float paid only what slack did not");
        assertEq(doors.writtenDown(address(venue)), fall);
    }

    function test_writeDown_aLaterWriteDownGoesLowerAndNeverHigher() public {
        _silentPastTheWindow();
        doors.writeDown(address(venue), 300e6, EVIDENCE);
        doors.writeDown(address(venue), 100e6, EVIDENCE);
        assertEq(core.aycMarked(address(venue)), 100e6);
        assertEq(doors.writtenDown(address(venue)), DEPOSIT - 100e6, "the falls add up");

        vm.expectRevert(abi.encodeWithSelector(ABOVE_WATERMARK, address(venue), 100e6 + 1, 100e6));
        doors.writeDown(address(venue), 100e6 + 1, EVIDENCE);
    }

    /// @dev The venue is not closed and keeps its silence: a second write-down needs no second mark, and the
    /// exposure cap is as listed
    function test_writeDown_leavesTheVenueOpenListedAndSilent() public {
        _silentPastTheWindow();
        doors.writeDown(address(venue), DEPOSIT / 2, EVIDENCE);

        assertEq(core.admissionParams(address(venue)).exposureCap, DEPOSIT, "the cap is as listed");
        assertEq(core.adapterCount(), 1, "still listed");
        (, address[] memory unreadable,) = core.aycStatus();
        assertEq(unreadable.length, 1, "still silent");
        doors.writeDown(address(venue), 0, EVIDENCE); // needs the stamp, which a write-down keeps
    }

    /// @dev Another venue is counted at what it reads, so the write-down of this one does not touch it
    function test_writeDown_countsTheOtherVenueAtItsOwnValue() public {
        _listSecond();
        _silentPastTheWindow();
        second.lose(SECOND_DEPOSIT / 2);
        uint256 floatBefore = core.aU();

        doors.writeDown(address(venue), 0, EVIDENCE);

        // The fall on this venue is booked against the float, and the other venue's unmarked loss is its own
        assertEq(core.aU(), floatBefore - DEPOSIT);
        assertEq(core.aycMarked(address(second)), SECOND_DEPOSIT, "the other venue's watermark did not move");
    }

    /// @dev The per-venue amount sits in the library's namespace, at the member after the retired flag, and
    /// not inside the registry struct
    function test_writeDown_theAmountSitsInTheNamespacedSlot() public {
        bytes32 location =
            keccak256(abi.encode(uint256(keccak256("vifi.storage.AycLib")) - 1)) & ~bytes32(uint256(0xff));
        assertEq(AycLib.AYC_STORAGE_LOCATION, location);
        bytes32 slot = keccak256(abi.encode(address(venue), bytes32(uint256(location) + 1)));
        assertEq(vm.load(address(core), slot), bytes32(0));
        _silentPastTheWindow();
        doors.writeDown(address(venue), DEPOSIT / 2, EVIDENCE);
        assertEq(vm.load(address(core), slot), bytes32(DEPOSIT - DEPOSIT / 2));
    }

    /// forge-config: default.fuzz.runs = 256
    /// forge-config: pr.fuzz.runs = 256
    /// forge-config: ci.fuzz.runs = 256
    /// forge-config: nightly.fuzz.runs = 256
    /// @dev Over any value written down to and any unrecognized gain, the float pays exactly the fall that slack
    /// did not cover, the watermark is w, and the booked claims stay inside the backing
    function test_fuzz_writeDown_booksTheFallPastSlackAndMovesTheWatermark(uint256 w, uint256 slack) public {
        w = bound(w, 0, DEPOSIT - 1);
        slack = bound(slack, 0, 2 * DEPOSIT);
        _donate(slack);
        _silentPastTheWindow();
        uint256 floatBefore = core.aU();
        uint256 fall = DEPOSIT - w;
        uint256 expected = fall > slack ? fall - slack : 0;

        doors.writeDown(address(venue), w, EVIDENCE);

        assertEq(floatBefore - core.aU(), expected, "the float paid the fall past slack");
        assertEq(core.aycMarked(address(venue)), w, "the watermark is w");
        assertEq(doors.writtenDown(address(venue)), fall, "the fall is outstanding");
        assertLe(core.aU(), usdc.balanceOf(address(core)) + _total(), "M_U <= value(AUM)");
    }

    /// forge-config: default.fuzz.runs = 256
    /// forge-config: pr.fuzz.runs = 256
    /// forge-config: ci.fuzz.runs = 256
    /// forge-config: nightly.fuzz.runs = 256
    /// @dev Over any venue watermark, a write-down at or above it reverts and one below it runs
    function test_fuzz_writeDown_theWatermarkIsTheCeilingOfW(uint256 deposit, uint256 w) public {
        // The first venue is already listed; a second listing is bounded by the ramp
        deposit = bound(deposit, 1e6, SECOND_DEPOSIT);
        FaultyAYCAdapter fresh = new FaultyAYCAdapter(address(core), address(usdc));
        core.listAdapter(address(fresh), _params(SECOND_DEPOSIT));
        core.deployIdle(address(fresh), deposit);
        fresh.setUnreadable(true);
        core.markYield();
        vm.warp(vm.getBlockTimestamp() + FREEZE);
        w = bound(w, 0, 2 * deposit);
        if (w > deposit) {
            vm.expectRevert(abi.encodeWithSelector(ABOVE_WATERMARK, address(fresh), w, deposit));
        } else if (w == deposit) {
            vm.expectRevert(abi.encodeWithSelector(NOT_BELOW_WATERMARK, address(fresh), w, deposit));
        }
        doors.writeDown(address(fresh), w, EVIDENCE);
        if (w < deposit) assertEq(core.aycMarked(address(fresh)), w);
    }
}
