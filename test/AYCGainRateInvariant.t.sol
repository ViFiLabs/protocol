// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {AYC_GAIN_BPS, AYC_GAIN_ELAPSED_CAP, AYC_GAIN_YEAR} from "src/lib/AycLib.sol";
import {GainRateHarness} from "test/lib/AycLibGainRate.t.sol";
import {AdapterAssetMock, BaseAYCAdapterHarness} from "test/utils/BaseAYCAdapterHarness.sol";

/// @notice Drives one venue with gains, losses, time and marks in any order. Every call is guarded, so no handler
/// call reverts. A mark checks, in the handler, that it booked no more than the rule allows for the venue's base and
/// the time since its last mark, and that the books stay backed
contract GainRateHandler is Test {
    uint256 internal constant ESCROW = 90e6;
    uint256 internal constant RATE = 2_000;
    uint256 internal constant MAX_EARN = 2e6;
    uint256 internal constant MAX_LOSS = 2e6;
    uint256 internal constant MAX_PASS = 20 days;
    // The venue's balance stays under 19/10 of its basis, short of its ceiling at 2x
    uint256 internal constant MAX_BALANCE = 190e6;

    AdapterAssetMock internal asset;
    GainRateHarness internal metaVifi;
    BaseAYCAdapterHarness internal venue;

    /// @dev Value that reached the venue as gain, the gain the marks booked, and the loss not yet marked
    uint256 public earned;
    uint256 public booked;
    uint256 public marks;
    uint256 internal unmarkedLoss;

    constructor(AdapterAssetMock _asset, GainRateHarness _metaVifi, BaseAYCAdapterHarness _venue) {
        asset = _asset;
        metaVifi = _metaVifi;
        venue = _venue;
    }

    function escrowBooked() public view returns (uint256) {
        return metaVifi.escrow() - ESCROW;
    }

    /// @dev What the venue reads above its watermark
    function gap() public view returns (uint256) {
        return metaVifi.valueGap(address(venue));
    }

    function earn(uint256 seed) external {
        uint256 amount = bound(seed, 0, MAX_EARN);
        if (asset.balanceOf(address(venue)) + amount > MAX_BALANCE) return;
        asset.mint(address(venue), amount);
        earned += amount;
    }

    /// @dev A loss the float can absorb in full, with the losses since the last mark counted, so the mark never
    /// reaches a shortfall
    function lose(uint256 seed) external {
        uint256 amount = bound(seed, 0, MAX_LOSS);
        if (unmarkedLoss + amount > metaVifi.aU() || amount > asset.balanceOf(address(venue))) return;
        asset.burn(address(venue), amount);
        unmarkedLoss += amount;
    }

    function pass(uint256 seed) external {
        vm.warp(vm.getBlockTimestamp() + bound(seed, 0, MAX_PASS));
    }

    function mark() external {
        uint256 base = Math.max(metaVifi.markedOf(address(venue)), venue.principal());
        uint256 elapsed = vm.getBlockTimestamp() - metaVifi.markedAtOf(address(venue));
        uint256 bound_ = Math.mulDiv(base, RATE * Math.min(elapsed, AYC_GAIN_ELAPSED_CAP), AYC_GAIN_BPS * AYC_GAIN_YEAR);
        uint256 y = metaVifi.mark();
        assertLe(y, bound_, "a mark booked past its bound");
        assertEq(metaVifi.residual(), 0, "a claim is unbacked after the mark");
        booked += y;
        marks++;
        unmarkedLoss = 0;
    }

    /// @dev Stops earning and losing and marks a week apart until the venue reads no more than its watermark. The
    /// loop is bounded: each mark books at least the base's allowance for a week while any gain is left
    function drain() external returns (bool done) {
        for (uint256 i = 0; i < 1_000; i++) {
            if (gap() == 0) return true;
            vm.warp(vm.getBlockTimestamp() + AYC_GAIN_ELAPSED_CAP);
            uint256 y = metaVifi.mark();
            booked += y;
            marks++;
        }
        return gap() == 0;
    }
}

/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract AYCGainRateInvariantTest is Test {
    uint256 internal constant START = 1_700_000_000;
    uint256 internal constant PRINCIPAL = 100e6;

    AdapterAssetMock internal asset;
    GainRateHarness internal metaVifi;
    BaseAYCAdapterHarness internal venue;
    GainRateHandler internal handler;

    function setUp() public {
        vm.warp(START);
        asset = new AdapterAssetMock();
        metaVifi = new GainRateHarness(IERC20(address(asset)));
        venue = new BaseAYCAdapterHarness(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), PRINCIPAL);
        metaVifi.listWithRate(address(venue), PRINCIPAL, 10_000, 2_000);
        metaVifi.deploy(address(venue), PRINCIPAL);
        handler = new GainRateHandler(asset, metaVifi, venue);
        targetContract(address(handler));
        bytes4[] memory skipped = new bytes4[](1);
        skipped[0] = GainRateHandler.drain.selector;
        excludeSelector(FuzzSelector({addr: address(handler), selectors: skipped}));
    }

    /// @dev The marks never booked more gain than the venue received: no gain is invented or counted twice
    function invariant_totalBookedNeverExceedsTheGainThatArrived() public view {
        assertLe(handler.booked(), handler.earned(), "more booked than arrived");
    }

    /// @dev The escrow holds exactly what the marks booked, once
    function invariant_theEscrowHoldsWhatTheMarksBooked() public view {
        assertEq(handler.escrowBooked(), handler.booked(), "the escrow and the marks disagree");
    }

    /// @dev Whatever the campaign did, the gain left over books in full once the venue is marked a week apart: the
    /// deferral loses nothing. Run after each campaign, so it needs no seed to reach a deferral
    function afterInvariant() public {
        assertTrue(handler.drain(), "a deferred gain did not book in full");
        assertLe(handler.booked(), handler.earned(), "more booked than arrived");
        assertEq(handler.escrowBooked(), handler.booked(), "the escrow and the marks disagree");
    }

    /// @dev A fixed walk through a deferral, so the property is proven without relying on a seed to find one
    function test_handler_aDeferredGainBooksInFullAfterTheDrain() public {
        handler.earn(2e6);
        handler.earn(2e6);
        handler.pass(1 days);
        handler.mark();
        assertGt(handler.gap(), 0, "the gain is deferred, not booked");
        assertLt(handler.booked(), handler.earned(), "part of it is still unbooked");
        assertTrue(handler.drain());
        assertEq(handler.booked(), handler.earned(), "and it books in full later");
        assertGt(handler.marks(), 2, "over more than one mark");
    }

    function test_handler_aLossBooksAtOnceBetweenDeferredMarks() public {
        handler.earn(2e6);
        handler.pass(1 days);
        handler.mark();
        handler.lose(1e6);
        handler.mark();
        assertEq(metaVifi.aU(), 10e6, "the deferred gain absorbed the loss: no bucket moved");
        handler.lose(2e6);
        handler.lose(2e6);
        handler.mark();
        assertLt(metaVifi.aU(), 10e6, "a fall past the deferred gain books at once, in the float");
        assertTrue(handler.drain());
    }
}
