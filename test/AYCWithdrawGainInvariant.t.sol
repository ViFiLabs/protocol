// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AYC_WITHDRAW_FRICTION_MAX} from "src/interfaces/IBaseAYCAdapter.sol";
import {WithdrawGainHarness} from "test/lib/AycLibWithdrawGain.t.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {HarvestOnWithdrawAdapter} from "test/utils/HarvestOnWithdrawAdapter.sol";

/// @notice Drives one venue that recognises gains inside its withdrawals, with gifts, pulls and marks in any order. The
/// guards keep the venue below its gain ceiling and short of a full pull, so every gain it recognises is one the
/// ledger must book exactly once. Every call is guarded, so a handler call never reverts
contract WithdrawGainHandler is Test {
    uint256 internal constant ESCROW = 90e6;
    uint256 internal constant MAX_GIFT = 1e6;
    uint256 internal constant MAX_HIDDEN = 1e6;
    // A pull takes at most half the venue's counted value, so it never empties it.
    uint256 internal constant MAX_PULL_DIVISOR = 2;
    // The venue stays under 19/10 of its basis, short of its ceiling at 2x.
    uint256 internal constant HEADROOM_NUM = 19;
    uint256 internal constant HEADROOM_DEN = 10;

    AdapterAssetMock internal asset;
    WithdrawGainHarness internal metaVifi;
    HarvestOnWithdrawAdapter internal venue;

    /// @dev Gain the venue recognised that the ledger must book: every gift, and every hidden gain that a pull took in
    /// above the friction bound
    uint256 public expected;
    uint256 public paid;
    uint256 public marks;

    constructor(AdapterAssetMock _asset, WithdrawGainHarness _metaVifi, HarvestOnWithdrawAdapter _venue) {
        asset = _asset;
        metaVifi = _metaVifi;
        venue = _venue;
    }

    function booked() public view returns (uint256) {
        return metaVifi.escrow() + paid - ESCROW;
    }

    function _underCeiling(uint256 gross) internal view returns (bool) {
        return gross <= venue.principal() * HEADROOM_NUM / HEADROOM_DEN;
    }

    function gift(uint256 seed) external {
        uint256 amount = bound(seed, 0, MAX_GIFT);
        if (!_underCeiling(asset.balanceOf(address(venue)) + amount + venue.hiddenGain())) return;
        asset.mint(address(venue), amount);
        expected += amount;
    }

    function queueHidden(uint256 seed) external {
        uint256 amount = bound(seed, 0, MAX_HIDDEN);
        if (!_underCeiling(asset.balanceOf(address(venue)) + amount)) return;
        venue.setHiddenGain(amount);
    }

    function pay(uint256 seed) external {
        uint256 live = venue.valuationInUSDC();
        uint256 limit = live / MAX_PULL_DIVISOR;
        // The escrow never drains: a gain has no live currency to credit once the escrow is empty
        if (limit > metaVifi.escrow() / MAX_PULL_DIVISOR) limit = metaVifi.escrow() / MAX_PULL_DIVISOR;
        if (limit == 0) return;
        uint256 amount = bound(seed, 1, limit);
        uint256 hidden = venue.hiddenGain();
        // The basis after the pull, as the adapter cuts it, and the gross value it then holds
        uint256 principalAfter = venue.principal() * (live - amount) / live;
        if (asset.balanceOf(address(venue)) + hidden - amount > principalAfter * HEADROOM_NUM / HEADROOM_DEN) return;
        metaVifi.pay(amount);
        paid += amount;
        // The pull carries the part of the hidden gain it paid, which is at most its own size. A carried part inside
        // the friction bound stays in the venue's slack, unbooked.
        uint256 carried = hidden < amount ? hidden : amount;
        expected += carried > AYC_WITHDRAW_FRICTION_MAX ? hidden : hidden - carried;
    }

    /// @dev A mark after a week books each recognised gain at most once, the gain a pull carried in full and the gain
    /// the venue still shows at the venue's rate. What it leaves unbooked is still in the venue, so a later mark can
    /// book it, and a second mark in the same block books nothing
    function markAndCheck() external {
        vm.warp(vm.getBlockTimestamp() + 7 days);
        metaVifi.mark();
        marks++;
        assertLe(booked(), expected, "no gain is booked twice");
        assertEq(metaVifi.pendingGain(), 0, "and nothing is left pending");
        assertGe(metaVifi.valueGap(address(venue)), expected - booked(), "what is not booked is still in the venue");
        assertEq(metaVifi.mark(), 0, "a second mark books nothing");
    }
}

/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract AYCWithdrawGainInvariantTest is Test {
    AdapterAssetMock internal asset;
    WithdrawGainHarness internal metaVifi;
    HarvestOnWithdrawAdapter internal venue;
    WithdrawGainHandler internal handler;

    function setUp() public {
        asset = new AdapterAssetMock();
        metaVifi = new WithdrawGainHarness(IERC20(address(asset)));
        venue = new HarvestOnWithdrawAdapter(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), 100e6);
        metaVifi.listWithGainBps(address(venue), 100e6, 10_000);
        metaVifi.deploy(address(venue), 100e6);
        handler = new WithdrawGainHandler(asset, metaVifi, venue);
        targetContract(address(handler));
    }

    /// @dev No gain is ever booked twice: the escrow never holds more than the venue recognised
    function invariant_noGainIsBookedTwice() public view {
        assertLe(handler.booked(), handler.expected(), "more booked than the venue recognised");
    }

    /// @dev Every booked claim stays backed
    function invariant_theBookedClaimsStayBacked() public view {
        assertEq(metaVifi.residual(), 0, "a claim is unbacked");
    }

    /// @dev The handler walks its paths in a fixed order, so the campaign does not rely on a seed to book a carried
    /// gain. The gift fits one week's allowance, so the mark books every gain the venue recognised, once
    function test_handler_booksAGainRecognisedInsideAPull() public {
        handler.gift(100_000);
        handler.queueHidden(1e6);
        handler.pay(20e6);
        assertGt(handler.expected(), 1e6, "a hidden gain above the friction bound was carried");
        handler.markAndCheck();
        assertEq(handler.booked(), handler.expected(), "every recognised gain is booked, once");
        assertEq(handler.marks(), 1);
    }

    /// @dev A gift beyond one week's allowance books in part, and the rest books at later marks until the ledger
    /// equals what the venue recognised
    function test_handler_aGiftBeyondTheAllowanceBooksOverSeveralMarks() public {
        handler.gift(1e6);
        handler.markAndCheck();
        assertLt(handler.booked(), handler.expected(), "the first mark books only the allowance");
        for (uint256 i = 0; i < 4 && handler.booked() < handler.expected(); i++) {
            handler.markAndCheck();
        }
        assertEq(handler.booked(), handler.expected(), "the rest books at later marks, once");
    }
}
