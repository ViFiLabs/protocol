// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AycMarkOrderHarness} from "test/AYCMarkOrder.t.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";

/// @notice A venue emptied by a payout with an unmarked loss, whose price source then goes silent. The
/// emptied venue counts at zero, so the next mark books the loss and no silence window can hide it.
contract AYCSilentEmptiedTest is Test {
    AdapterAssetMock internal asset;
    AycMarkOrderHarness internal metaVifi;
    FaultyAYCAdapter internal first;
    FaultyAYCAdapter internal second;

    function setUp() public {
        asset = new AdapterAssetMock();
        metaVifi = new AycMarkOrderHarness(IERC20(address(asset)));
        first = new FaultyAYCAdapter(address(metaVifi), address(asset));
        second = new FaultyAYCAdapter(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), 100e6);
        metaVifi.list(address(first), 78e6);
        metaVifi.list(address(second), 22e6);
        metaVifi.deploy(address(first), 78e6);
        metaVifi.deploy(address(second), 22e6);
    }

    function test_silentEmptiedVenueLossIsBookedAtTheNextMark() public {
        _emptyWithLoss();
        first.setUnreadable(true);
        uint256 floatBefore = metaVifi.aU();

        metaVifi.mark();

        assertEq(metaVifi.residual(), 0, "the mark books the loss although the venue is silent");
        assertEq(metaVifi.aU(), floatBefore - 5e6, "booked against the float");
    }

    function test_silentEmptiedVenueMatchesTheReadableCase() public {
        _emptyWithLoss();
        uint256 snapshot = vm.snapshotState();
        metaVifi.mark();
        uint256 floatReadable = metaVifi.aU();
        vm.revertToState(snapshot);

        first.setUnreadable(true);
        metaVifi.mark();

        assertEq(metaVifi.aU(), floatReadable, "silence does not change what the mark books");
    }

    /// @dev A gain paid out of a venue that then goes silent is booked once.
    function test_emptiedVenueWithGainThenSilentBooksOnce() public {
        asset.mint(address(first), 10e6);
        metaVifi.pay(88e6);
        assertEq(first.principal(), 0);
        assertEq(metaVifi.pendingGain(), 10e6);
        first.setUnreadable(true);

        uint256 booked = metaVifi.mark();

        assertEq(booked, 10e6, "the gain is booked once");
        assertEq(metaVifi.pendingGain(), 0);
        assertEq(metaVifi.mark(), 0, "and not again");
    }

    /// @dev The payout takes the first venue's whole live value, 73e6; its watermark keeps the 5e6 loss.
    function _emptyWithLoss() internal {
        first.lose(5e6);
        metaVifi.pay(73e6);
        assertEq(first.principal(), 0);
        assertEq(metaVifi.residual(), 5e6, "the loss is unbooked and visible as residual");
    }
}
