// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {TEST_GAIN_RATE_BPS} from "test/utils/AycCaps.sol";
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
import {BreakableWipeableVault} from "test/utils/BreakableWipeableVault.sol";
import {WipeableVault} from "test/utils/WipeableVault.sol";

/// @notice The retired-venue doors this suite reads, written as an interface so that the suite compiles against the
/// code before them
interface IRetiredVenueViews {
    function recoverRetiredVenue(address venue) external returns (uint256 redeemed);
}

/// @notice The real core with four venues that lost everything: each closed row answers zero with its basis left, and
/// the Curator frees every place by delisting it
contract AYCRetireVenueTest is Test {
    uint256 internal constant VENUE_DEPOSIT = 1e6;
    uint256 internal constant MAX_VENUES = 4;
    // Light caps, so that four venues fit the one-transaction gas bound.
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
    MetaVifi internal metaVifi;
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
        metaVifi = MetaVifi(
            CoreProxy.wrap(
                address(
                    new MetaVifi(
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
                            graceWindowCeiling: 30 days,
                            pendingLossWindow: 7 days
                        }),
                        address(this)
                    )
                ),
                DataTypes.RampParams({initialBps: 500, stepBps: 500, ceilingBps: 4_000, window: 7 days})
            )
        );
        governance.bindMetaVifi(address(metaVifi));
        metaVifi.setVault(address(this));
        metaVifi.setKeeper(address(this));

        usdc.mint(address(this), 100e6);
        usdc.approve(address(metaVifi), 100e6);
        metaVifi.putFloat(100e6);

        for (uint256 i = 0; i < vaults.length; i++) {
            vaults[i] = new BreakableWipeableVault(IERC20(address(usdc)));
            adapters[i] = new ERC4626Adapter(address(metaVifi), address(usdc), address(vaults[i]));
        }
    }

    function _list(uint256 index) internal {
        metaVifi.listAdapter(
            address(adapters[index]),
            DataTypes.AdmissionParams(VENUE_DEPOSIT, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, READ_GAS, WRITE_GAS)
        );
    }

    function _fund(uint256 count) internal {
        for (uint256 i = 0; i < count; i++) {
            _list(i);
            metaVifi.deployIdle(address(adapters[i]), VENUE_DEPOSIT);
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
        metaVifi.stepAdapterCap(address(adapter), 0, 0, 0);
        uint256 shares = vaults[index].balanceOf(address(adapter));
        vm.recordLogs();
        metaVifi.delistAdapter(address(adapter));
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 2, "a delisting and a retirement, with no sweep event");
        assertEq(logs[0].topics[0], IAYCRegistry.AdapterDelisted.selector);
        assertEq(logs[1].topics[0], RETIRED_TOPIC);
        assertEq(adapter.principal(), VENUE_DEPOSIT, "the basis stays in the adapter");
        assertEq(vaults[index].balanceOf(address(adapter)), shares, "and so do the shares");
        assertEq(metaVifi.aycMarked(address(adapter)), 0);
    }

    function test_delistAdapter_fourDeadRowsRetireAndAFifthVenueLists() public {
        _fund(MAX_VENUES);
        for (uint256 i = 0; i < MAX_VENUES; i++) {
            _wipe(i);
        }
        metaVifi.markYield();
        assertEq(metaVifi.adapterCount(), MAX_VENUES, "all four dead rows hold a place");
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueLimitReached.selector, MAX_VENUES));
        _list(MAX_VENUES);

        for (uint256 i = 0; i < MAX_VENUES; i++) {
            _retire(i);
        }
        assertEq(metaVifi.adapterCount(), 0, "every place is free");
        _list(MAX_VENUES);
        assertEq(metaVifi.adapterCount(), 1);
    }

    function test_delistAdapter_oneDeadRowAmongHealthyVenuesFreesItsPlace() public {
        _fund(MAX_VENUES);
        _wipe(MAX_VENUES - 1);
        metaVifi.markYield();
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueLimitReached.selector, MAX_VENUES));
        _list(MAX_VENUES);

        _retire(MAX_VENUES - 1);
        assertEq(metaVifi.adapterCount(), MAX_VENUES - 1, "the healthy rows stay");
        _list(MAX_VENUES);
        assertEq(metaVifi.adapterCount(), MAX_VENUES);
    }

    function test_delistAdapter_anOpenDeadRowIsRefusedUntilTheCuratorClosesIt() public {
        _fund(1);
        _wipe(0);
        metaVifi.markYield();
        uint256 watermark = metaVifi.aycMarked(address(adapters[0]));
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.AYC__VenueNotEmpty.selector, address(adapters[0]), VENUE_DEPOSIT, watermark, 0
            )
        );
        metaVifi.delistAdapter(address(adapters[0]));
        _retire(0);
    }

    /// @dev The retired flag lives in the AYC library's namespace, at the ERC-7201 location of its name
    function test_retire_theFlagSitsInTheNamespacedSlot() public {
        bytes32 location =
            keccak256(abi.encode(uint256(keccak256("vifi.storage.AycLib")) - 1)) & ~bytes32(uint256(0xff));
        assertEq(AycLib.AYC_STORAGE_LOCATION, location, "the namespace constant follows the standard formula");
        bytes32 flagSlot = keccak256(abi.encode(address(adapters[0]), location));

        _fund(1);
        assertEq(vm.load(address(metaVifi), flagSlot), bytes32(0), "not retired while listed");
        _wipe(0);
        metaVifi.markYield();
        _retire(0);
        assertEq(vm.load(address(metaVifi), flagSlot), bytes32(uint256(1)), "retired");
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
        metaVifi.markYield();
        _retire(0);

        usdc.mint(address(vaults[0]), 50e6); // the vault recovers, to a retired adapter's shares
        vm.expectRevert(abi.encodeWithSelector(VENUE_RETIRED, address(adapters[0])));
        metaVifi.listAdapter(
            address(adapters[0]),
            DataTypes.AdmissionParams(VENUE_DEPOSIT, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, READ_GAS, WRITE_GAS)
        );
        assertEq(metaVifi.adapterCount(), 0);
    }

    /// @dev A retired venue whose vault still pays nothing redeems nothing: its value reads zero while its principal
    /// stays, so there is no pull and no sweep
    function test_recoverRetiredVenue_aDeadVaultPaysNothing() public {
        _fund(1);
        _wipe(0);
        metaVifi.markYield();
        _retire(0);
        IRetiredVenueViews doors = IRetiredVenueViews(address(metaVifi));

        uint256 redeemed = doors.recoverRetiredVenue(address(adapters[0]));

        assertEq(redeemed, 0);
        assertEq(metaVifi.pendingGain(), 0);
        assertEq(adapters[0].principal(), VENUE_DEPOSIT, "the principal stays");
    }

    /// @dev Value that returns to the dead vault is redeemed to the core as idle USDC, slack that no mark books and
    /// that joins no pending gain, and the address stays outside the registry
    function test_recoverRetiredVenue_redeemsValueThatReturnsAsSlackAndNeverRelists() public {
        _fund(1);
        _wipe(0);
        metaVifi.markYield();
        _retire(0);
        IRetiredVenueViews doors = IRetiredVenueViews(address(metaVifi));
        uint256 idleBefore = usdc.balanceOf(address(metaVifi));
        uint256 navBefore = metaVifi.nav();
        usdc.mint(address(vaults[0]), VENUE_DEPOSIT / 2);

        uint256 redeemed = doors.recoverRetiredVenue(address(adapters[0]));

        assertGt(redeemed, 0, "the returned value came out");
        assertEq(usdc.balanceOf(address(metaVifi)) - idleBefore, redeemed, "as idle USDC");
        assertEq(metaVifi.pendingGain(), 0, "nothing joins the pending gain");
        assertEq(metaVifi.nav(), navBefore, "and the NAV did not move");
        assertEq(metaVifi.adapterCount(), 0, "the adapter is not in the registry");
        vm.expectRevert(abi.encodeWithSelector(VENUE_RETIRED, address(adapters[0])));
        _list(0);
    }

    function _giftShares(uint256 index, uint256 amount) internal {
        usdc.mint(address(this), amount);
        usdc.approve(address(vaults[index]), amount);
        vaults[index].deposit(amount, address(adapters[index]));
    }

    function _setBroken(uint256 index, bool value) internal {
        BreakableWipeableVault(address(vaults[index])).setBroken(value);
    }

    /// @dev Four listed venues are empty and one holds gifted shares behind a preview that reverts. The Curator
    /// removes it, its place is free for a new venue, the adapter never lists again, and the gift comes back as slack
    /// once the preview answers
    function test_delistAdapter_anEmptyVenueWithGiftedSharesAndABrokenPreviewRetiresAndFreesItsPlace() public {
        for (uint256 i = 0; i < MAX_VENUES; i++) {
            _list(i);
        }
        uint256 gift = 5e6;
        _giftShares(0, gift);
        _setBroken(0, true);
        assertEq(adapters[0].principal(), 0);
        assertEq(metaVifi.aycMarked(address(adapters[0])), 0);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueLimitReached.selector, MAX_VENUES));
        _list(MAX_VENUES);

        uint256 shares = vaults[0].balanceOf(address(adapters[0]));
        vm.recordLogs();
        metaVifi.delistAdapter(address(adapters[0]));
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 2, "a delisting and a retirement, with no sweep event");
        assertEq(logs[0].topics[0], IAYCRegistry.AdapterDelisted.selector);
        assertEq(logs[1].topics[0], RETIRED_TOPIC);
        assertEq(logs[1].data, abi.encode(uint256(0)), "no principal was left");
        assertEq(vaults[0].balanceOf(address(adapters[0])), shares, "the shares stay in the adapter");

        assertEq(metaVifi.adapterCount(), MAX_VENUES - 1, "the place is free");
        _list(MAX_VENUES);
        assertEq(metaVifi.adapterCount(), MAX_VENUES);
        vm.expectRevert(abi.encodeWithSelector(VENUE_RETIRED, address(adapters[0])));
        _list(0);

        IRetiredVenueViews doors = IRetiredVenueViews(address(metaVifi));
        vm.expectRevert("BreakableWipeableVault: preview broken");
        doors.recoverRetiredVenue(address(adapters[0]));

        _setBroken(0, false);
        uint256 idleBefore = usdc.balanceOf(address(metaVifi));
        uint256 redeemed = doors.recoverRetiredVenue(address(adapters[0]));
        assertEq(redeemed, gift, "the gift comes back");
        assertEq(usdc.balanceOf(address(metaVifi)) - idleBefore, gift, "as idle USDC");
        assertEq(metaVifi.pendingGain(), 0, "and joins no pending gain");
        assertEq(vaults[0].balanceOf(address(adapters[0])), 0);
    }

    /// @dev A venue with a basis is not empty: a broken preview keeps it listed, as before
    function test_delistAdapter_aFundedVenueWithABrokenPreviewStaysListed() public {
        _fund(1);
        _setBroken(0, true);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__UnreadableVenue.selector, address(adapters[0])));
        metaVifi.delistAdapter(address(adapters[0]));
        assertEq(metaVifi.adapterCount(), 1);
    }

    function test_recoverRetiredVenue_refusesAnAddressThatWasNeverRetired() public {
        _fund(1);
        vm.expectRevert(abi.encodeWithSelector(NOT_RETIRED, address(adapters[0])));
        IRetiredVenueViews(address(metaVifi)).recoverRetiredVenue(address(adapters[0]));
    }
}
