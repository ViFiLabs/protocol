// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {aycValueOf} from "test/utils/AycViews.sol";
import {AycFixture} from "test/Ayc.t.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice A gain books only from slack above every booked claim, including the manager purse
///. The purse moves dollars from `A_U` to `T_U` and no USDC, so the backing still
/// covers every booked claim and the slack these tests measure is the true slack.
contract MarkGainBookedTest is AycFixture {
    uint256 internal constant VENUE_DEPOSIT = 10_000e6;
    uint256 internal constant PURSE = 5_000e6;
    uint256 internal constant MOVE = 1_000e6;

    FaultyAYCAdapter internal first;
    FaultyAYCAdapter internal second;
    bytes32 internal id;

    function setUp() public override {
        super.setUp();
        // Two default-cap venues are the most a listing admits, so the fixture's Sky venue leaves
        meta.delistAdapter(address(adapter));
        first = new FaultyAYCAdapter(address(meta), Addresses.USDC);
        second = new FaultyAYCAdapter(address(meta), Addresses.USDC);
        _listAboveTheRamp(
            meta,
            address(first),
            DataTypes.AdmissionParams(
                100_000e6, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        _listAboveTheRamp(
            meta,
            address(second),
            DataTypes.AdmissionParams(
                100_000e6, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        id = _createNgn();
        vm.prank(lp);
        meta.accrueManagerFee(PURSE);
        assertEq(meta.tU(), PURSE);
    }

    /// @dev Adds to the venue balance. `fundUSDC` sets it, which would make a gain a loss.
    function _donate(address to, uint256 amount) internal {
        fundUSDC(address(this), amount);
        IERC20(Addresses.USDC).transfer(to, amount);
    }

    function _booked() internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        return meta.aU() + meta.tU() + c.sU + c.hU + c.qU + c.bU;
    }

    function _backing() internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(meta)) + aycValueOf(meta);
    }

    function _slack() internal view returns (uint256) {
        uint256 backing = _backing();
        uint256 booked = _booked();
        assertGe(backing, booked, "the backing covers every booked claim");
        return backing - booked;
    }

    /// @dev A loss inside the slack on one venue and an equal gain on another leave net backing
    /// unchanged, so the gain may book only what slack there was before.
    function test_markYield_offsettingMovesBookNoGainBeyondTheSlack() public {
        meta.deployIdle(address(first), VENUE_DEPOSIT);
        meta.deployIdle(address(second), VENUE_DEPOSIT);
        uint256 slackBefore = _slack();
        assertLt(slackBefore, MOVE);

        first.lose(MOVE);
        _donate(address(second), MOVE);
        uint256 sUBefore = meta.currency(id).sU;

        uint256 y = keeper.markYield();

        assertEq(y, slackBefore);
        assertEq(meta.currency(id).sU, sUBefore + y);
        assertLe(_booked(), _backing());
    }

    /// @dev A silent venue's watermark is not confirmed backing, so a gain elsewhere cannot draw
    /// on it, even when the watermark is below the purse plus the reserved float.
    function test_markYield_silentWatermarkBelowProtectedClaimsHoldsTheGain() public {
        uint256 watermark = PURSE / 2;
        meta.deployIdle(address(first), watermark);
        meta.deployIdle(address(second), VENUE_DEPOSIT);
        // The donation below is real slack, so it must stay under the held watermark.
        assertLt(_slack() + MOVE, watermark);

        first.setUnreadable(true);
        _donate(address(second), MOVE);
        uint256 sUBefore = meta.currency(id).sU;

        assertEq(keeper.markYield(), 0);
        assertEq(meta.currency(id).sU, sUBefore);
    }
}
