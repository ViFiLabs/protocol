// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {Errors} from "src/utils/Errors.sol";
import {AycMarkOrderHarness} from "test/AYCMarkOrder.t.sol";
import {WipeableVault} from "test/utils/WipeableVault.sol";

/// @notice Drives two venues through losses, closings, delistings and relistings in any order. Each delisting and each
/// relisting is predicted from the venue's state, and the call either succeeds as predicted or reverts with the
/// predicted error, so a handler call never reverts
contract RetireHandler is Test {
    uint256 internal constant CAP = 4e6;
    uint256 internal constant MAX_GIFT = 3;
    // The float needs a margin of one raw unit to absorb the rounding the second funded venue carves.
    uint256 internal constant FLOAT_MARGIN = 2;
    // The error is written as a signature, so that the suite compiles against the code before it.
    bytes4 internal constant VENUE_RETIRED = bytes4(keccak256("AYC__VenueRetired(address)"));

    MockUSDC internal usdc;
    AycMarkOrderHarness internal core;
    WipeableVault[2] internal vaults;
    ERC4626Adapter[2] internal adapters;

    bool[2] public retired;
    bool[2] public wiped;
    uint256 public retirements;
    uint256 public ordinaryDelistings;
    uint256 public relistRefusals;

    constructor(
        MockUSDC _usdc,
        AycMarkOrderHarness _core,
        WipeableVault[2] memory _vaults,
        ERC4626Adapter[2] memory _adapters
    ) {
        usdc = _usdc;
        core = _core;
        vaults = _vaults;
        adapters = _adapters;
    }

    function adapterAt(uint256 index) external view returns (address) {
        return address(adapters[index]);
    }

    function wipe(uint256 seed) external {
        uint256 i = seed % 2;
        address adapter = address(adapters[i]);
        if (core.listedOf(adapter)) {
            uint256 value = adapters[i].valuationInUSDC();
            if (value + core.residual() + FLOAT_MARGIN > core.aU()) return;
        }
        vaults[i].realizeTotalLoss();
        wiped[i] = true;
    }

    function gift(uint256 seed, uint256 amountSeed) external {
        usdc.mint(address(vaults[seed % 2]), bound(amountSeed, 0, MAX_GIFT));
    }

    function markNow() external {
        core.mark();
    }

    function close(uint256 seed) external {
        address adapter = address(adapters[seed % 2]);
        if (!core.listedOf(adapter) || core.closedOf(adapter)) return;
        core.closeVenue(adapter);
    }

    function deposit(uint256 seed, uint256 amountSeed) external {
        uint256 i = seed % 2;
        address adapter = address(adapters[i]);
        if (!core.listedOf(adapter) || core.closedOf(adapter) || wiped[i]) return;
        uint256 principal = adapters[i].principal();
        if (principal >= CAP) return;
        core.deploy(adapter, bound(amountSeed, 1, CAP - principal));
    }

    /// @dev The delisting rule as the registry states it: a venue with no basis must hold no watermark and read zero,
    /// and a venue with a basis must be closed, read zero and hold at most the rounding reserve as a watermark
    function delist(uint256 seed) external {
        uint256 i = seed % 2;
        ERC4626Adapter adapter = adapters[i];
        if (!core.listedOf(address(adapter))) return;
        uint256 principal = adapter.principal();
        uint256 live = adapter.valuationInUSDC();
        uint256 watermark = core.markedOf(address(adapter));
        bool allowed = live == 0
            && (principal == 0
                    ? watermark == 0
                    : core.closedOf(address(adapter)) && watermark <= core.roundingReserve());
        if (!allowed) {
            vm.expectRevert(
                abi.encodeWithSelector(Errors.AYC__VenueNotEmpty.selector, address(adapter), principal, watermark, live)
            );
            core.delist(address(adapter));
            return;
        }
        uint256 shares = vaults[i].balanceOf(address(adapter));
        core.delist(address(adapter));
        assertFalse(core.listedOf(address(adapter)), "the row left");
        if (principal == 0) {
            ordinaryDelistings++;
            return;
        }
        retired[i] = true;
        retirements++;
        assertEq(adapter.principal(), principal, "a retired adapter keeps its basis");
        assertEq(vaults[i].balanceOf(address(adapter)), shares, "and its shares");
        assertEq(core.markedOf(address(adapter)), 0, "and holds no watermark");
    }

    function relist(uint256 seed) external {
        uint256 i = seed % 2;
        address adapter = address(adapters[i]);
        if (core.listedOf(adapter)) {
            vm.expectRevert(abi.encodeWithSelector(Errors.AYC__AlreadyListed.selector, adapter));
            core.list(adapter, CAP);
        } else if (retired[i]) {
            vm.expectRevert(abi.encodeWithSelector(VENUE_RETIRED, adapter));
            core.list(adapter, CAP);
            relistRefusals++;
        } else {
            core.list(adapter, CAP);
        }
    }

    /// @dev Value that appears in the vault of a retired adapter is booked by no mark
    function giftToRetired(uint256 seed, uint256 amountSeed) external {
        uint256 i = seed % 2;
        if (!retired[i]) return;
        core.mark();
        uint256 escrowBefore = core.escrow();
        usdc.mint(address(vaults[i]), bound(amountSeed, 1, CAP));
        assertEq(core.mark(), 0, "a retired adapter's value books nothing");
        assertEq(core.escrow(), escrowBefore);
    }
}

/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract AYCRetireInvariantTest is Test {
    uint256 internal constant CAP = 4e6;

    MockUSDC internal usdc;
    AycMarkOrderHarness internal core;
    WipeableVault[2] internal vaults;
    ERC4626Adapter[2] internal adapters;
    RetireHandler internal handler;

    function setUp() public {
        vm.warp(1_700_000_000);
        usdc = new MockUSDC();
        core = new AycMarkOrderHarness(IERC20(address(usdc)));
        for (uint256 i = 0; i < 2; i++) {
            vaults[i] = new WipeableVault(IERC20(address(usdc)));
            adapters[i] = new ERC4626Adapter(address(core), address(usdc), address(vaults[i]));
        }
        usdc.mint(address(core), 100e6);
        core.list(address(adapters[0]), CAP);
        core.list(address(adapters[1]), CAP);
        core.deploy(address(adapters[0]), CAP); // the second venue starts empty
        handler = new RetireHandler(usdc, core, vaults, adapters);
        targetContract(address(handler));
    }

    /// @dev A retired adapter is never in the registry, and the registry holds exactly the venues that are listed
    function invariant_aRetiredAdapterStaysOutOfTheRegistry() public view {
        uint256 listed;
        for (uint256 i = 0; i < 2; i++) {
            address adapter = handler.adapterAt(i);
            if (handler.retired(i)) assertFalse(core.listedOf(adapter), "a retired adapter is listed");
            if (core.listedOf(adapter)) listed++;
        }
        assertEq(core.venueCount(), listed, "the registry holds the listed venues");
    }

    /// @dev The handler walks its paths in a fixed order, so the campaign does not rely on a seed to reach a retirement
    function test_handler_retiresARelistRefusalAndAnOrdinaryDelisting() public {
        handler.wipe(0);
        handler.markNow();
        handler.close(0);
        handler.delist(0);
        assertEq(handler.retirements(), 1);
        assertTrue(handler.retired(0));
        handler.relist(0);
        assertEq(handler.relistRefusals(), 1);
        handler.giftToRetired(0, 3e6);
        handler.delist(1); // the venue that never took a deposit leaves by the ordinary rule
        assertEq(handler.ordinaryDelistings(), 1);
        handler.relist(1);
        assertEq(core.venueCount(), 1);
    }
}
