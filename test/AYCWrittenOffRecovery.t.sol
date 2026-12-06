// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AycMarkOrderHarness} from "test/AYCMarkOrder.t.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";

/// @notice What a written-down venue owes back, from the write-down to the recovery: a payout that books a gain
/// back lowers the amount, a removal stores it, and the recovery books at most it, once
/// @dev The core is the library harness over two venues. The first venue goes stale, which a mark stamps and a
/// write-down accepts, and it still pays a pull. The second venue holds the rest of the books, so the backing stays
/// above the claims unless a test silences it
contract AYCWrittenOffRecoveryTest is Test {
    uint256 internal constant FIRST_IN = 5e6;
    uint256 internal constant SECOND_IN = 95e6;
    uint256 internal constant WINDOW = 7 days;
    uint256 internal constant MAX_AGE = 21 days;
    uint256 internal constant START = 1_700_000_000;

    AdapterAssetMock internal asset;
    AycMarkOrderHarness internal core;
    FaultyAYCAdapter internal first;
    FaultyAYCAdapter internal second;

    function setUp() public {
        vm.warp(START);
        asset = new AdapterAssetMock();
        core = new AycMarkOrderHarness(IERC20(address(asset)));
        first = new FaultyAYCAdapter(address(core), address(asset));
        second = new FaultyAYCAdapter(address(core), address(asset));
        asset.mint(address(core), FIRST_IN + SECOND_IN);
        core.list(address(first), FIRST_IN);
        core.list(address(second), SECOND_IN);
        core.deploy(address(first), FIRST_IN);
        core.deploy(address(second), SECOND_IN);
    }

    /// @dev The first venue's price goes stale, a mark stamps it, its freeze window passes and the Curator writes it
    /// down to zero
    function _writeDownFirst() internal {
        first.setPriceUpdatedAt(vm.getBlockTimestamp() - MAX_AGE - 1);
        core.mark();
        vm.warp(vm.getBlockTimestamp() + WINDOW);
        core.writeDown(address(first), 0);
        assertEq(core.writtenDownOf(address(first)), FIRST_IN, "fixture: the whole position is written down");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                A payout book-back and the amount           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A payout from the written-down venue books value back through the pending gain, so what the venue still
    /// owes falls by it. The recovery then books only the rest, and the venue's whole book-back is what was written
    /// down
    function test_payout_bookBackLowersTheWrittenDownAmountSoTheRecoveryBooksOnlyTheRest() public {
        _writeDownFirst();
        uint256 paid = 2e6;
        core.pay(paid);
        assertEq(core.pendingGain(), paid, "the payout carries the value above the zero watermark");
        assertEq(core.writtenDownOf(address(first)), FIRST_IN - paid, "and lowers what the venue owes");

        assertEq(core.mark(), paid, "the mark books it");
        assertEq(core.writtenDownOf(address(first)), FIRST_IN - paid, "once");

        core.forceDelist(address(first));
        assertEq(core.writtenOffOf(address(first)), FIRST_IN - paid, "the removal stores the rest");

        // A donation brings the adapter back to its old size, and the recovery still books only the amount owed.
        asset.mint(address(first), paid);
        (uint256 redeemed, uint256 booked) = core.recover(address(first));
        assertEq(redeemed, FIRST_IN, "the adapter paid its balance");
        assertEq(booked, FIRST_IN - paid, "the recovery books the rest and no more");
        assertEq(core.writtenOffOf(address(first)), 0);
        assertEq(paid + booked, FIRST_IN, "the book-back is what was written down");
    }

    /// @dev A payout above what is owed lowers it to zero and no further
    function test_payout_bookBackPastTheWrittenDownAmountLeavesZero() public {
        _writeDownFirst();
        // The venue gains value above what it was written down by, so a payout can pass the amount owed.
        asset.mint(address(first), 1e6);
        core.pay(FIRST_IN + 1e6 - 1);
        assertEq(core.writtenDownOf(address(first)), 0);
    }
}
