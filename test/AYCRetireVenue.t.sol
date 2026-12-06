// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Vm} from "@forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {AycLib} from "src/lib/AycLib.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {WipeableVault} from "test/utils/WipeableVault.sol";

/// @notice The retired-venue doors this suite reads, written as an interface so that the suite compiles against the
/// code before them
interface IRetiredVenueViews {
    function writtenOff(address venue) external view returns (uint256);
    function recoverRetiredVenue(address venue) external returns (uint256 redeemed, uint256 claimed);
}

/// @notice The real core with five venues that lost everything: each closed row answers zero with its basis left, and
/// the Curator frees every place by delisting it
contract AYCRetireVenueTest is Test {
    uint256 internal constant VENUE_DEPOSIT = 1e6;
    uint256 internal constant MAX_VENUES = 5;
    // Light caps, so that five venues fit the one-transaction gas bound.
    uint256 internal constant READ_GAS = 100_000;
    uint256 internal constant WRITE_GAS = 150_000;
    // The compiled slots of the two core variables that follow the AYC registry.
    uint256 internal constant THETA_CLOCK_SLOT = 37;
    uint256 internal constant DEPTH_NEXT_AT_SLOT = 38;
    // The error and the event are written as signatures, so that the suite compiles against the code before them.
    bytes4 internal constant VENUE_RETIRED = bytes4(keccak256("AYC__VenueRetired(address)"));
    bytes4 internal constant NOT_RETIRED = bytes4(keccak256("AYC__NotRetired(address)"));
    bytes32 internal constant RETIRED_TOPIC = keccak256("AdapterRetired(address,uint256)");

    MockUSDC internal usdc;
    MetaVifi internal core;
    WipeableVault[6] internal vaults;
    ERC4626Adapter[6] internal adapters;

    function setUp() public {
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

        usdc.mint(address(this), 100e6);
        usdc.approve(address(core), 100e6);
        core.putFloat(100e6);

        for (uint256 i = 0; i < vaults.length; i++) {
            vaults[i] = new WipeableVault(IERC20(address(usdc)));
            adapters[i] = new ERC4626Adapter(address(core), address(usdc), address(vaults[i]));
        }
    }

    function _list(uint256 index) internal {
        core.listAdapter(
            address(adapters[index]),
            DataTypes.AdmissionParams(VENUE_DEPOSIT, 2_000, 21 days, 7 days, READ_GAS, WRITE_GAS)
        );
    }

    function _fund(uint256 count) internal {
        for (uint256 i = 0; i < count; i++) {
            _list(i);
            core.deployIdle(address(adapters[i]), VENUE_DEPOSIT);
        }
    }

    function _wipe(uint256 index) internal {
        vaults[index].realizeTotalLoss();
        assertGt(vaults[index].balanceOf(address(adapters[index])), 0, "the loss leaves the adapter's shares");
        assertEq(adapters[index].valuationInUSDC(), 0, "the venue still answers, with zero");
    }

    /// @dev Closes the row and delists it, and checks what a retirement leaves behind
    function _retire(uint256 index) internal {
        ERC4626Adapter adapter = adapters[index];
        core.stepAdapterCap(address(adapter), 0, 0, 0);
        uint256 shares = vaults[index].balanceOf(address(adapter));
        // The mark booked the venue's fall in value: what the watermark lost is what the venue owes, and what is left
        // of it sits inside the rounding reserve.
        uint256 watermark = core.aycMarked(address(adapter));
        vm.recordLogs();
        core.delistAdapter(address(adapter));
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 2, "a delisting and a retirement, with no sweep event");
        assertEq(logs[0].topics[0], IAYCRegistry.AdapterDelisted.selector);
        assertEq(logs[1].topics[0], RETIRED_TOPIC);
        assertEq(adapter.principal(), VENUE_DEPOSIT, "the basis stays in the adapter");
        assertEq(vaults[index].balanceOf(address(adapter)), shares, "and so do the shares");
        assertEq(core.aycMarked(address(adapter)), 0);
        assertEq(
            IRetiredVenueViews(address(core)).writtenOff(address(adapter)),
            VENUE_DEPOSIT - watermark,
            "the written-off amount is the loss the mark booked"
        );
    }

    function test_delistAdapter_fiveDeadRowsRetireAndASixthVenueLists() public {
        _fund(MAX_VENUES);
        for (uint256 i = 0; i < MAX_VENUES; i++) {
            _wipe(i);
        }
        core.markYield();
        assertEq(core.adapterCount(), MAX_VENUES, "all five dead rows hold a place");
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueLimitReached.selector, MAX_VENUES));
        _list(MAX_VENUES);

        for (uint256 i = 0; i < MAX_VENUES; i++) {
            _retire(i);
        }
        assertEq(core.adapterCount(), 0, "every place is free");
        _list(MAX_VENUES);
        assertEq(core.adapterCount(), 1);
    }

    function test_delistAdapter_oneDeadRowAmongHealthyVenuesFreesItsPlace() public {
        _fund(MAX_VENUES);
        _wipe(MAX_VENUES - 1);
        core.markYield();
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueLimitReached.selector, MAX_VENUES));
        _list(MAX_VENUES);

        _retire(MAX_VENUES - 1);
        assertEq(core.adapterCount(), MAX_VENUES - 1, "the healthy rows stay");
        _list(MAX_VENUES);
        assertEq(core.adapterCount(), MAX_VENUES);
    }

    function test_delistAdapter_anOpenDeadRowIsRefusedUntilTheCuratorClosesIt() public {
        _fund(1);
        _wipe(0);
        core.markYield();
        uint256 watermark = core.aycMarked(address(adapters[0]));
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.AYC__VenueNotEmpty.selector, address(adapters[0]), VENUE_DEPOSIT, watermark, 0
            )
        );
        core.delistAdapter(address(adapters[0]));
        _retire(0);
    }

    /// @dev The retired flag lives in the AYC library's namespace, at the ERC-7201 location of its name
    function test_retire_theFlagSitsInTheNamespacedSlot() public {
        bytes32 location =
            keccak256(abi.encode(uint256(keccak256("vifi.storage.AycLib")) - 1)) & ~bytes32(uint256(0xff));
        assertEq(AycLib.AYC_STORAGE_LOCATION, location, "the namespace constant follows the standard formula");
        bytes32 flagSlot = keccak256(abi.encode(address(adapters[0]), location));

        _fund(1);
        assertEq(vm.load(address(core), flagSlot), bytes32(0), "not retired while listed");
        _wipe(0);
        core.markYield();
        _retire(0);
        assertEq(vm.load(address(core), flagSlot), bytes32(uint256(1)), "retired");
    }

    /// @dev The AYC registry takes no new member: the slots after it stay where they were, so that nothing appended
    /// inside the registry moves the core's later storage
    function test_layout_theSlotsAfterTheAycRegistryStayPut() public view {
        string memory json = vm.readFile("out/MetaVifi.sol/MetaVifi.json");
        string memory clock = vm.parseJsonString(json, ".storageLayout.storage[?(@.label=='thetaClockOf')].slot");
        string memory depth = vm.parseJsonString(json, ".storageLayout.storage[?(@.label=='depthNextAt')].slot");
        assertEq(vm.parseUint(clock), THETA_CLOCK_SLOT, "the theta clock slot");
        assertEq(vm.parseUint(depth), DEPTH_NEXT_AT_SLOT, "the depth cooldown slot");
    }

    function test_listAdapter_aRetiredAdapterIsRefusedThroughTheCore() public {
        _fund(1);
        _wipe(0);
        core.markYield();
        _retire(0);

        usdc.mint(address(vaults[0]), 50e6); // the vault recovers, to a retired adapter's shares
        vm.expectRevert(abi.encodeWithSelector(VENUE_RETIRED, address(adapters[0])));
        core.listAdapter(
            address(adapters[0]), DataTypes.AdmissionParams(VENUE_DEPOSIT, 2_000, 21 days, 7 days, READ_GAS, WRITE_GAS)
        );
        assertEq(core.adapterCount(), 0);
    }

    /// @dev A retired venue whose vault still pays nothing redeems nothing: its value reads zero while its principal
    /// stays, so there is no pull and no sweep, and the stored amount is untouched
    function test_recoverRetiredVenue_aDeadVaultPaysNothingAndKeepsTheStoredAmount() public {
        _fund(1);
        _wipe(0);
        core.markYield();
        _retire(0);
        IRetiredVenueViews doors = IRetiredVenueViews(address(core));
        uint256 stored = doors.writtenOff(address(adapters[0]));
        assertGt(stored, 0, "fixture: the mark booked the loss, so the venue owes it");

        (uint256 redeemed, uint256 claimed) = doors.recoverRetiredVenue(address(adapters[0]));

        assertEq(redeemed, 0);
        assertEq(claimed, 0);
        assertEq(doors.writtenOff(address(adapters[0])), stored, "the stored amount stays");
        assertEq(adapters[0].principal(), VENUE_DEPOSIT, "and so does the principal");
    }

    /// @dev Value that returns to the dead vault is redeemed to the core as idle USDC. The claim waits in the pending
    /// gain, which books nothing with no live currency to receive it, and the address stays outside the registry
    function test_recoverRetiredVenue_redeemsValueThatReturnsAndNeverRelists() public {
        _fund(1);
        _wipe(0);
        core.markYield();
        _retire(0);
        IRetiredVenueViews doors = IRetiredVenueViews(address(core));
        uint256 idleBefore = usdc.balanceOf(address(core));
        usdc.mint(address(vaults[0]), VENUE_DEPOSIT / 2);

        (uint256 redeemed, uint256 claimed) = doors.recoverRetiredVenue(address(adapters[0]));

        assertGt(redeemed, 0, "the returned value came out");
        assertEq(usdc.balanceOf(address(core)) - idleBefore, redeemed, "as idle USDC");
        assertEq(claimed, redeemed, "all of it is claimed, since less than the stored amount came back");
        assertEq(core.pendingGain(), claimed, "and waits in the pending gain");
        assertEq(core.markYield(), 0, "with no live currency a mark books nothing");
        assertEq(core.pendingGain(), claimed, "so it still waits");
        assertEq(core.adapterCount(), 0, "the adapter is not in the registry");
        vm.expectRevert(abi.encodeWithSelector(VENUE_RETIRED, address(adapters[0])));
        _list(0);
    }

    function test_recoverRetiredVenue_refusesAnAddressThatWasNeverRetired() public {
        _fund(1);
        vm.expectRevert(abi.encodeWithSelector(NOT_RETIRED, address(adapters[0])));
        IRetiredVenueViews(address(core)).recoverRetiredVenue(address(adapters[0]));
    }
}
