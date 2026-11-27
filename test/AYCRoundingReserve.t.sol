// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {AycMarkOrderHarness, FractionalQuoteAYCAdapter} from "test/AYCMarkOrder.t.sol";

/// @notice The rounding reserve is slack, not a locked buffer. A real loss under the reserve is absorbed by
/// it without a ledger write, and later independent quote rounding can then exceed the one-unit dust until
/// the next mark.
contract AYCRoundingReserveTest is Test {
    MockUSDC internal asset;
    AycMarkOrderHarness internal core;
    FractionalQuoteAYCAdapter internal first;
    FractionalQuoteAYCAdapter internal second;
    FractionalQuoteAYCAdapter internal third;

    function setUp() public {
        asset = new MockUSDC();
        core = new AycMarkOrderHarness(IERC20(address(asset)));
        first = new FractionalQuoteAYCAdapter(address(core), address(asset));
        second = new FractionalQuoteAYCAdapter(address(core), address(asset));
        third = new FractionalQuoteAYCAdapter(address(core), address(asset));
        asset.mint(address(core), 100e6);
        core.splitEscrow(30e6, 20e6);
        core.list(address(first), 40e6);
        core.list(address(second), 30e6);
        core.seedVenue(address(third), 30e6, 2_000);
        core.deploy(address(first), 40e6);
        core.deploy(address(second), 30e6);
        core.deploy(address(third), 30e6);
    }

    function test_realLossInsideTheReserveThenNoiseExceedsTheDust() public {
        assertEq(core.roundingReserve(), 2);
        assertEq(core.residual(), 0);

        vm.prank(address(first));
        asset.transfer(address(0xdead), 2);
        assertEq(core.residual(), 0, "the reserve absorbs the real loss without a ledger write");

        // Two sub-unit rate changes each floor a quote down by one raw unit.
        second.setRate(1e18 - 1);
        third.setRate(1e18 - 1);
        assertEq(core.residual(), 2, "independent rounding now exceeds the one-unit dust before a mark");

        core.mark();
        assertEq(core.residual(), 0, "one mark settles it");
    }

    function test_withoutTheRealLossNoiseStaysInsideTheDust() public {
        second.setRate(1e18 - 1);
        third.setRate(1e18 - 1);
        assertEq(core.residual(), 0);

        first.setRate(1e18 - 1);
        assertEq(core.residual(), 1);
    }
}
