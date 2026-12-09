// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Errors} from "src/utils/Errors.sol";
import {AYCSilentStampBase} from "test/AYCSilentStamp.t.sol";

/// @notice The keeper door this suite drives, written as an interface so that the suite compiles against the code
/// before it
interface IWriteDownKeeperDoor {
    function writeDown(address venue, uint256 w, bytes32 evidence) external;
}

/// @notice The Curator's write-down of a silent venue against the vault's price doors. A write-down is admitted
/// one day before the venue's freeze window ends, and the doors stay shut until it ends, so a write-down scheduled
/// to become valid at its admission lands before `fulfillEpoch`, `deposit` and `mint` can price the venue at its
/// old watermark
/// @dev Local core, vault, keeper and one venue over a mock USDC, with no fork. A redemption is queued for an epoch
/// that falls due inside the last day of the venue's window
contract AYCWriteDownDoorsTest is AYCSilentStampBase {
    // How long before its freeze window ends a write-down is admitted.
    uint256 internal constant WRITE_DOWN_LEAD = 1 days;
    bytes32 internal constant EVIDENCE = keccak256("post-mortem");
    bytes4 internal constant FREEZE_NOT_OVER = bytes4(keccak256("AYC__FreezeNotOver(address,uint256)"));

    uint256 internal opensAt;
    uint256 internal endsAt;
    uint64 internal eligible;

    /// @dev A queued redemption, the venue holding half the vault's USDC, and the venue going silent so that the epoch
    /// falls due half a lead after the write-down is admitted
    function _silenceAroundTheEpoch() internal {
        usdc.mint(lp, DEPOSIT);
        vm.startPrank(lp);
        IERC20(address(usdc)).approve(address(vault), DEPOSIT);
        uint256 shares = vault.deposit(DEPOSIT, lp);
        vault.requestRedeem(shares / 2, lp, lp);
        vm.stopPrank();
        metaVifi.deployIdle(address(venue), IN_VENUE);
        (, eligible,,,,) = vault.epochAt(1);

        uint256 stamp = eligible - _freezeWindow() + WRITE_DOWN_LEAD / 2;
        assertGt(stamp, vm.getBlockTimestamp(), "setup: the silence starts after the request");
        vm.warp(stamp);
        venue.setUnreadable(true);
        keeper.markYield();
        opensAt = stamp + _freezeWindow() - WRITE_DOWN_LEAD;
        endsAt = stamp + _freezeWindow();
        assertLt(opensAt, eligible, "setup: the epoch falls due after the write-down is admitted");
        assertLt(eligible, endsAt, "setup: and before the window ends");
    }

    function _writeDown(uint256 w) internal {
        IWriteDownKeeperDoor(address(keeper)).writeDown(address(venue), w, EVIDENCE);
    }

    /// @dev The write-down is refused one second before it is admitted, lands at the first second, and the three price
    /// doors stay shut at the venue's lowered watermark until the window ends. fulfillEpoch is no earlier than
    /// the epoch's own time, so it is tried when the epoch falls due
    function test_writeDown_landsInTheLeadWhileTheDoorsStayShut() public {
        _silenceAroundTheEpoch();
        uint256 w = IN_VENUE / 2;

        vm.warp(opensAt - 1);
        vm.expectRevert(abi.encodeWithSelector(FREEZE_NOT_OVER, address(venue), opensAt));
        _writeDown(w);

        vm.warp(opensAt);
        _writeDown(w);
        assertEq(metaVifi.aycMarked(address(venue)), w, "the write-down landed at the first second");

        vm.warp(eligible);
        bytes memory frozen = abi.encodeWithSelector(Errors.AYC__VenueFrozen.selector, w);
        vm.expectRevert(frozen);
        vault.fulfillEpoch();
        usdc.mint(lp, 2 * DEPOSIT);
        vm.startPrank(lp);
        IERC20(address(usdc)).approve(address(vault), 2 * DEPOSIT);
        vm.expectRevert(frozen);
        vault.deposit(1e6, lp);
        vm.expectRevert(frozen);
        vault.mint(1e18, lp);
        vm.stopPrank();

        vm.warp(endsAt - 1);
        vm.expectRevert(frozen);
        vault.fulfillEpoch();
    }

    /// @dev At the end of the window the doors open on the written-down watermark. A mark and fulfillEpoch, in either
    /// order, strike the same price, and that price is below the one the venue's old watermark gives
    function test_writeDown_atTheWindowEndBothOrdersStrikeTheSamePrice() public {
        _silenceAroundTheEpoch();
        uint256 snapshot = vm.snapshotState();

        // Control: no write-down, so the venue is counted at its old watermark.
        vm.warp(endsAt);
        vault.fulfillEpoch();
        (,,, uint256 unwrittenPrice,,) = vault.epochAt(1);
        assertTrue(vm.revertToState(snapshot));

        vm.warp(opensAt);
        _writeDown(IN_VENUE / 2);
        vm.warp(endsAt);
        snapshot = vm.snapshotState();

        vault.fulfillEpoch();
        keeper.markYield();
        (,,, uint256 fulfilFirst,,) = vault.epochAt(1);
        assertTrue(vm.revertToState(snapshot));

        keeper.markYield();
        vault.fulfillEpoch();
        (,,, uint256 markFirst,,) = vault.epochAt(1);

        assertEq(fulfilFirst, markFirst, "the order of the mark and the strike does not move the price");
        assertLt(fulfilFirst, unwrittenPrice, "the price carries the write-down");
    }

    /// @dev A write-down to zero leaves nothing held at the venue, so the doors have nothing to guard and open at
    /// once, which is the same as a venue that is empty
    function test_writeDown_toZeroOpensTheDoorsAtOnce() public {
        _silenceAroundTheEpoch();
        vm.warp(eligible);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueFrozen.selector, IN_VENUE));
        vault.fulfillEpoch();

        _writeDown(0);
        vault.fulfillEpoch();
        (,,, uint256 price,,) = vault.epochAt(1);
        assertGt(price, 0, "the epoch is priced on the venue's written-down value");
    }
}

/// @notice The same suite on a venue listed at the shortest freeze window, 4 days: the Curator's longest delay, 3
/// days, plus the write-down lead. An operation scheduled in the block that stamps the silence is valid when the
/// write-down is admitted, whatever delay the Curator carries
contract AYCWriteDownAtTheFloorTest is AYCWriteDownDoorsTest {
    uint32 internal constant LONGEST_CURATOR_DELAY = 3 days;
    bytes4 internal constant NOT_READY = bytes4(keccak256("AccessManagerNotReady(bytes32)"));

    function _freezeWindow() internal pure override returns (uint256) {
        return 4 days;
    }

    /// @dev A Curator at the longest delay schedules the write-down in the block that stamps the silence. It is not
    /// ready one second before it is admitted, executes at the first second, which is a lead before the window
    /// ends, and the three price doors stay shut at the lowered watermark until the window ends
    function test_writeDown_scheduledAtTheStampLandsWhenItIsAdmittedWhileTheDoorsStayShut() public {
        address curator = makeAddr("delayedCurator");
        governance.grantRole(governance.CURATOR_ROLE(), curator, LONGEST_CURATOR_DELAY);
        _silenceAroundTheEpoch();
        uint256 w = IN_VENUE / 2;

        bytes memory data = abi.encodeCall(IWriteDownKeeperDoor.writeDown, (address(venue), w, EVIDENCE));
        vm.prank(curator);
        governance.schedule(address(keeper), data, 0);
        assertEq(vm.getBlockTimestamp() + LONGEST_CURATOR_DELAY, opensAt, "the delay ends when it is admitted");

        bytes32 operation = governance.hashOperation(curator, address(keeper), data);
        vm.warp(opensAt - 1);
        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(NOT_READY, operation));
        governance.execute(address(keeper), data);

        vm.warp(opensAt);
        vm.prank(curator);
        governance.execute(address(keeper), data);
        assertEq(metaVifi.aycMarked(address(venue)), w, "the scheduled write-down landed when it was admitted");

        vm.warp(eligible);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueFrozen.selector, w));
        vault.fulfillEpoch();
        vm.warp(endsAt - 1);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueFrozen.selector, w));
        vault.fulfillEpoch();
    }
}
