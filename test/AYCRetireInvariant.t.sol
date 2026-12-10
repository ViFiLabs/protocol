// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {Errors} from "src/utils/Errors.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {AycMarkOrderHarness} from "test/AYCMarkOrder.t.sol";
import {WipeableVault} from "test/utils/WipeableVault.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";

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
    bytes4 internal constant SILENCE_NOT_MARKED = bytes4(keccak256("AYC__SilenceNotMarked(address)"));
    bytes4 internal constant FREEZE_NOT_OVER = bytes4(keccak256("AYC__FreezeNotOver(address,uint256)"));
    bytes4 internal constant NOT_SILENT = bytes4(keccak256("AYC__VenueNotSilent(address)"));
    bytes4 internal constant NOT_BELOW_WATERMARK =
        bytes4(keccak256("AYC__WriteDownNotBelowWatermark(address,uint256,uint256)"));
    bytes4 internal constant WATERMARK_NOT_ZERO = bytes4(keccak256("AYC__WatermarkNotZero(address,uint256)"));
    uint256 internal constant FREEZE = 7 days;
    // How long before its freeze window ends a write-down is admitted.
    uint256 internal constant WRITE_DOWN_LEAD = 1 days;

    MockUSDC internal usdc;
    AycMarkOrderHarness internal metaVifi;
    WipeableVault[2] internal vaults;
    ERC4626Adapter[2] internal adapters;
    FaultyAYCAdapter internal silent;

    // The sum of the falls the Curator wrote down on the silent venue, which bounds what the venue can pay back into
    // the books.
    uint256 public writtenDownTotal;
    bool public silentRetired;
    uint256 public writeDowns;
    uint256 public forceDelistings;
    uint256 public recoveries;
    bool[2] public retired;
    bool[2] public wiped;
    uint256 public retirements;
    uint256 public ordinaryDelistings;
    uint256 public relistRefusals;
    // What the books gained from, and gave to, the outside, so a gain over the campaign is bounded by its sources.
    uint256 public escrowStart;
    uint256 public giftedTotal;
    uint256 public paidOutTotal;
    uint256 public payouts;

    constructor(
        MockUSDC _usdc,
        AycMarkOrderHarness _metaVifi,
        WipeableVault[2] memory _vaults,
        ERC4626Adapter[2] memory _adapters,
        FaultyAYCAdapter _silent
    ) {
        usdc = _usdc;
        metaVifi = _metaVifi;
        vaults = _vaults;
        adapters = _adapters;
        silent = _silent;
        escrowStart = _metaVifi.escrow();
    }

    function silentAddress() external view returns (address) {
        return address(silent);
    }

    function adapterAt(uint256 index) external view returns (address) {
        return address(adapters[index]);
    }

    function wipe(uint256 seed) external {
        uint256 i = seed % 2;
        address adapter = address(adapters[i]);
        if (metaVifi.listedOf(adapter)) {
            uint256 value = adapters[i].valuationInUSDC();
            if (value + metaVifi.residual() + FLOAT_MARGIN > metaVifi.aU()) return;
        }
        vaults[i].realizeTotalLoss();
        wiped[i] = true;
    }

    function gift(uint256 seed, uint256 amountSeed) external {
        uint256 amount = bound(amountSeed, 0, MAX_GIFT);
        usdc.mint(address(vaults[seed % 2]), amount);
        giftedTotal += amount;
    }

    function markNow() external {
        _mark();
    }

    function _mark() internal returns (uint256 y) {
        y = metaVifi.mark();
    }

    function close(uint256 seed) external {
        address adapter = address(adapters[seed % 2]);
        if (!metaVifi.listedOf(adapter) || metaVifi.closedOf(adapter)) return;
        metaVifi.closeVenue(adapter);
    }

    function deposit(uint256 seed, uint256 amountSeed) external {
        uint256 i = seed % 2;
        address adapter = address(adapters[i]);
        if (!metaVifi.listedOf(adapter) || metaVifi.closedOf(adapter) || wiped[i]) return;
        uint256 principal = adapters[i].principal();
        if (principal >= CAP) return;
        metaVifi.deploy(adapter, bound(amountSeed, 1, Math.min(CAP - principal, metaVifi.aU())));
    }

    /// @dev The delisting rule as the registry states it: a venue with no basis must hold no watermark and read zero,
    /// and a venue with a basis must be closed, read zero and hold at most the rounding reserve as a watermark
    function delist(uint256 seed) external {
        uint256 i = seed % 2;
        ERC4626Adapter adapter = adapters[i];
        if (!metaVifi.listedOf(address(adapter))) return;
        uint256 principal = adapter.principal();
        uint256 live = adapter.valuationInUSDC();
        uint256 watermark = metaVifi.markedOf(address(adapter));
        bool allowed = live == 0
            && (principal == 0
                    ? watermark == 0
                    : metaVifi.closedOf(address(adapter)) && watermark <= metaVifi.roundingReserve());
        if (!allowed) {
            vm.expectRevert(
                abi.encodeWithSelector(Errors.AYC__VenueNotEmpty.selector, address(adapter), principal, watermark, live)
            );
            metaVifi.delist(address(adapter));
            return;
        }
        uint256 shares = vaults[i].balanceOf(address(adapter));
        metaVifi.delist(address(adapter));
        assertFalse(metaVifi.listedOf(address(adapter)), "the row left");
        if (principal == 0) {
            ordinaryDelistings++;
            return;
        }
        retired[i] = true;
        retirements++;
        assertEq(adapter.principal(), principal, "a retired adapter keeps its basis");
        assertEq(vaults[i].balanceOf(address(adapter)), shares, "and its shares");
        assertEq(metaVifi.markedOf(address(adapter)), 0, "and holds no watermark");
    }

    function relist(uint256 seed) external {
        uint256 i = seed % 2;
        address adapter = address(adapters[i]);
        if (metaVifi.listedOf(adapter)) {
            vm.expectRevert(abi.encodeWithSelector(Errors.AYC__AlreadyListed.selector, adapter));
            metaVifi.listLight(adapter, CAP);
        } else if (retired[i]) {
            vm.expectRevert(abi.encodeWithSelector(VENUE_RETIRED, adapter));
            metaVifi.listLight(adapter, CAP);
            relistRefusals++;
        } else {
            metaVifi.listLight(adapter, CAP);
        }
    }

    /// @dev Value that appears in the vault of a retired adapter is booked by no mark
    function giftToRetired(uint256 seed, uint256 amountSeed) external {
        uint256 i = seed % 2;
        if (!retired[i]) return;
        _mark();
        uint256 escrowBefore = metaVifi.escrow();
        usdc.mint(address(vaults[i]), bound(amountSeed, 1, CAP));
        assertEq(_mark(), 0, "a retired adapter's value books nothing");
        assertEq(metaVifi.escrow(), escrowBefore);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*          The silent venue: write-down, removal, recovery   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function silentDeposit(uint256 amountSeed) external {
        if (!metaVifi.listedOf(address(silent)) || silent.unreadable()) return;
        uint256 principal = silent.principal();
        uint256 room = Math.min(CAP - Math.min(principal, CAP), metaVifi.aU());
        if (room == 0) return;
        metaVifi.deploy(address(silent), bound(amountSeed, 1, room));
    }

    function silentToggle(uint256 seed) external {
        if (silentRetired) return;
        silent.setUnreadable(seed % 2 == 0);
    }

    function advance(uint256 seed) external {
        vm.warp(block.timestamp + bound(seed, 0, 8 days));
    }

    /// @dev Each call is predicted from the venue's state and either succeeds as predicted or reverts with the
    /// predicted error. A success lowers the watermark to w and never leaves more unbooked
    /// loss than before
    function writeDownSilent(uint256 wSeed) external {
        address venue = address(silent);
        if (!metaVifi.listedOf(venue)) return;
        uint256 watermark = metaVifi.markedOf(venue);
        uint256 w = bound(wSeed, 0, watermark);
        uint256 since = metaVifi.silentSinceOf(venue);
        if (w == watermark) {
            vm.expectRevert(abi.encodeWithSelector(NOT_BELOW_WATERMARK, venue, w, watermark));
            metaVifi.writeDown(venue, w);
            return;
        }
        if (since == 0) {
            vm.expectRevert(abi.encodeWithSelector(SILENCE_NOT_MARKED, venue));
            metaVifi.writeDown(venue, w);
            return;
        }
        if (block.timestamp < since + FREEZE - WRITE_DOWN_LEAD) {
            vm.expectRevert(abi.encodeWithSelector(FREEZE_NOT_OVER, venue, since + FREEZE - WRITE_DOWN_LEAD));
            metaVifi.writeDown(venue, w);
            return;
        }
        // An empty venue reads as a trusted zero even when its price source fails.
        if (!silent.unreadable() || silent.principal() == 0) {
            vm.expectRevert(abi.encodeWithSelector(NOT_SILENT, venue));
            metaVifi.writeDown(venue, w);
            return;
        }
        // The float must cover the fall, as for a wipe, or the harness reports a shortfall.
        if (watermark - w + metaVifi.residual() + FLOAT_MARGIN > metaVifi.aU()) return;
        uint256 residualBefore = metaVifi.residual();
        metaVifi.writeDown(venue, w);
        assertEq(metaVifi.markedOf(venue), w, "the watermark is w");
        assertLe(metaVifi.residual(), residualBefore, "no unbooked loss is left behind");
        writtenDownTotal += watermark - w;
        writeDowns++;
    }

    /// @dev A payout that the venues alone fund, drawn on the silent venue after it answers again. A write-down has
    /// lowered its watermark, so the pull pays above it and the value above is carried into the pending gain
    function payOut(uint256 seed) external {
        address venue = address(silent);
        if (!metaVifi.listedOf(venue)) return;
        silent.setUnreadable(false);
        uint256 amount = bound(seed, 0, silent.valuationInUSDC());
        if (amount == 0 || amount > metaVifi.escrow()) return;
        uint256 watermark = metaVifi.markedOf(venue);
        uint256 pendingBefore = metaVifi.pendingGain();
        metaVifi.payFromVenues(amount);
        uint256 carried = amount > watermark ? amount - watermark : 0;
        assertEq(metaVifi.pendingGain() - pendingBefore, carried, "the pull above the watermark is carried");
        assertEq(
            metaVifi.markedOf(venue), watermark > amount ? watermark - amount : 0, "the watermark falls by the pull"
        );
        paidOutTotal += amount;
        payouts++;
    }

    function forceDelistSilent() external {
        address venue = address(silent);
        if (!metaVifi.listedOf(venue)) return;
        uint256 since = metaVifi.silentSinceOf(venue);
        uint256 watermark = metaVifi.markedOf(venue);
        if (since == 0) {
            vm.expectRevert(abi.encodeWithSelector(SILENCE_NOT_MARKED, venue));
        } else if (block.timestamp < since + FREEZE) {
            vm.expectRevert(abi.encodeWithSelector(FREEZE_NOT_OVER, venue, since + FREEZE));
        } else if (watermark != 0) {
            vm.expectRevert(abi.encodeWithSelector(WATERMARK_NOT_ZERO, venue, watermark));
        } else {
            metaVifi.forceDelist(venue);
            assertFalse(metaVifi.listedOf(venue), "the row left");
            assertTrue(metaVifi.retiredOf(venue), "and the address is retired");
            silentRetired = true;
            forceDelistings++;
            return;
        }
        metaVifi.forceDelist(venue);
    }

    function relistSilent() external {
        address venue = address(silent);
        if (metaVifi.listedOf(venue)) return;
        assertTrue(silentRetired, "only a removed venue is unlisted");
        vm.expectRevert(abi.encodeWithSelector(VENUE_RETIRED, venue));
        metaVifi.listLight(venue, CAP);
        relistRefusals++;
    }

    /// @dev The removed venue's adapter loses part of what it holds before a recovery, so a recovery returns less
    function loseSilent(uint256 seed) external {
        if (!silentRetired) return;
        silent.lose(bound(seed, 0, usdc.balanceOf(address(silent))));
    }

    /// @dev A recovery moves the adapter's USDC into the core as idle slack and changes no claim: the float, the
    /// escrow and the pending gain stay as they were
    function recoverSilent(uint256 giftSeed) external {
        if (!silentRetired) return;
        address venue = address(silent);
        silent.setUnreadable(false);
        usdc.mint(venue, bound(giftSeed, 0, MAX_GIFT));
        uint256 floatBefore = metaVifi.aU();
        uint256 pendingBefore = metaVifi.pendingGain();
        uint256 escrowBefore = metaVifi.escrow();
        uint256 idleBefore = metaVifi.idle();
        uint256 redeemed = metaVifi.recover(venue);
        assertEq(metaVifi.idle() - idleBefore, redeemed, "what the adapter paid is idle in the core");
        assertEq(metaVifi.aU(), floatBefore, "the recovery moves no float");
        assertEq(metaVifi.pendingGain(), pendingBefore, "the recovery adds nothing to the pending gain");
        assertEq(metaVifi.escrow(), escrowBefore, "the recovery credits no currency");
        recoveries++;
    }
}

/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract AYCRetireInvariantTest is Test {
    uint256 internal constant CAP = 4e6;
    // Rounding that each of the ERC-4626 venues may leave in the books.
    uint256 internal constant GAIN_ROUNDING = 4;

    MockUSDC internal usdc;
    AycMarkOrderHarness internal metaVifi;
    WipeableVault[2] internal vaults;
    ERC4626Adapter[2] internal adapters;
    FaultyAYCAdapter internal silent;
    RetireHandler internal handler;

    function setUp() public {
        vm.warp(1_700_000_000);
        usdc = new MockUSDC();
        metaVifi = new AycMarkOrderHarness(IERC20(address(usdc)));
        for (uint256 i = 0; i < 2; i++) {
            vaults[i] = new WipeableVault(IERC20(address(usdc)));
            adapters[i] = new ERC4626Adapter(address(metaVifi), address(usdc), address(vaults[i]));
        }
        usdc.mint(address(metaVifi), 100e6);
        // The silent venue is listed first, so a payout draws on it before the others.
        silent = new FaultyAYCAdapter(address(metaVifi), address(usdc));
        metaVifi.listLight(address(silent), CAP);
        metaVifi.listLight(address(adapters[0]), CAP);
        metaVifi.listLight(address(adapters[1]), CAP);
        metaVifi.deploy(address(adapters[0]), CAP); // the second venue starts empty
        handler = new RetireHandler(usdc, metaVifi, vaults, adapters, silent);
        targetContract(address(handler));
    }

    /// @dev A retired adapter is never in the registry, and the registry holds exactly the venues that are listed
    function invariant_aRetiredAdapterStaysOutOfTheRegistry() public view {
        uint256 listed;
        for (uint256 i = 0; i < 2; i++) {
            address adapter = handler.adapterAt(i);
            if (handler.retired(i)) assertFalse(metaVifi.listedOf(adapter), "a retired adapter is listed");
            if (metaVifi.listedOf(adapter)) listed++;
        }
        if (metaVifi.listedOf(address(silent))) listed++;
        assertEq(metaVifi.venueCount(), listed, "the registry holds the listed venues");
    }

    /// @dev The escrow gains what the venues gift, and what the silent venue pays out of what was written down through
    /// a pull above its lowered watermark: nothing else books. A recovery is not a source, since its USDC is slack
    function invariant_theEscrowGainIsBoundedByGiftsAndWriteDowns() public view {
        uint256 gained = metaVifi.escrow() + handler.paidOutTotal() - handler.escrowStart();
        assertLe(
            gained,
            handler.giftedTotal() + handler.writtenDownTotal() + GAIN_ROUNDING,
            "the escrow gained more than its sources"
        );
    }

    /// @dev A mark leaves the booked claims inside what backs them, up to the rounding of the venues
    function invariant_aMarkLeavesTheBooksInsideTheBacking() public {
        metaVifi.mark();
        assertLe(metaVifi.residual(), GAIN_ROUNDING, "booked claims exceed their backing");
    }

    /// @dev A removed venue is outside the registry
    function invariant_aRemovedSilentVenueIsNeverListed() public view {
        if (handler.silentRetired()) assertFalse(metaVifi.listedOf(address(silent)), "a removed venue is listed");
    }

    /// @dev The handler writes the silent venue down, removes it, is refused a relisting and recovers it in a fixed
    /// order, so the campaign does not rely on a seed to reach any of them
    function test_handler_writesDownRemovesAndRecoversTheSilentVenue() public {
        handler.silentDeposit(3e6);
        handler.silentToggle(0); // silent
        handler.markNow(); // stamps the silence
        handler.writeDownSilent(0); // before the window: refused as predicted
        handler.advance(type(uint256).max); // eight days
        handler.writeDownSilent(0); // to zero
        assertEq(handler.writeDowns(), 1);
        assertEq(metaVifi.markedOf(address(silent)), 0);
        handler.forceDelistSilent();
        assertEq(handler.forceDelistings(), 1);
        handler.relistSilent();
        assertEq(handler.relistRefusals(), 1);
        handler.recoverSilent(0);
        assertEq(handler.recoveries(), 1);
        assertEq(metaVifi.pendingGain(), 0, "the recovery carried nothing");
        assertEq(metaVifi.venueCount(), 2, "the other two venues are untouched");
    }

    /// @dev The removed venue's adapter pays part of what it held, and a second recovery brings only what arrived since
    function test_handler_recoversWhatTheAdapterHoldsAsSlackTwice() public {
        handler.silentDeposit(3e6);
        handler.silentToggle(0); // silent
        handler.markNow(); // stamps the silence
        handler.advance(type(uint256).max); // eight days
        handler.writeDownSilent(0); // to zero
        handler.forceDelistSilent();
        uint256 idleBefore = metaVifi.idle();
        handler.loseSilent(1e6);
        handler.recoverSilent(0);
        assertEq(metaVifi.idle() - idleBefore, 2e6, "the adapter paid what it still held");
        assertEq(metaVifi.pendingGain(), 0, "and the recovery carried nothing");
        usdc.mint(address(silent), 1e6);
        handler.recoverSilent(0);
        assertEq(handler.recoveries(), 2);
        assertEq(metaVifi.idle() - idleBefore, 3e6, "the second recovery brings what arrived since");
        assertEq(metaVifi.pendingGain(), 0);
    }

    /// @dev The silent venue is written down, answers again and pays out above its lowered watermark: the pull is
    /// carried into the pending gain, and the recovery of the rest leaves the pending gain as it was
    function test_handler_paysOutOfAWrittenDownVenueThatAnswersAgain() public {
        handler.silentDeposit(3e6);
        handler.silentToggle(0); // silent
        handler.markNow(); // stamps the silence
        handler.advance(type(uint256).max); // eight days
        handler.writeDownSilent(0); // to zero
        handler.silentToggle(1); // answers again, with the stamp still set
        handler.payOut(1e6);
        assertEq(handler.payouts(), 1);
        assertEq(metaVifi.markedOf(address(silent)), 0);
        assertEq(metaVifi.pendingGain(), 1e6, "the pull is carried");
        handler.forceDelistSilent();
        assertEq(handler.forceDelistings(), 1);
        handler.recoverSilent(1);
        assertEq(handler.recoveries(), 1);
        assertEq(metaVifi.pendingGain(), 1e6, "the recovery leaves the pending gain as it was");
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
        assertEq(metaVifi.venueCount(), 2, "the relisted venue and the silent venue");
    }
}
