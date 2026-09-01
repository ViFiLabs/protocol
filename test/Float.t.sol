// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {Core} from "src/Core.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract FloatTest is ForkFixture {
    Core internal core;

    function setUp() public override {
        super.setUp();
        core = new Core(
            Addresses.USDC,
            Addresses.CNGN,
            address(new ChainlinkRateSource(Addresses.NGN_USD_FEED)),
            Addresses.CURVE_NG_FACTORY,
            Addresses.POOL_MANAGER
        );
    }

    /// @dev Checks both sides: aU must move, and the USDC must actually have left the
    /// caller and landed on the core. A version that credits aU without pulling the
    /// tokens would still pass an aU-only assertion.
    function test_putFloat_increasesAu() public {
        fundUSDC(lp, 500e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), 500e6);
        core.putFloat(500e6);
        vm.stopPrank();

        assertEq(core.aU(), 500e6, "float");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(core)), 500e6, "core custodied the USDC");
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), 0, "caller's USDC actually left");
    }

    /// @dev Checks both sides of the draw too: aU falls, the caller receives the USDC,
    /// and the core's own balance falls by the same amount — not just a bookkeeping
    /// decrement with no matching transfer.
    function test_drawFloat_returnsUsdc() public {
        fundUSDC(lp, 500e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), 500e6);
        core.putFloat(500e6);
        core.drawFloat(200e6);
        vm.stopPrank();

        assertEq(core.aU(), 300e6, "float after draw");
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), 200e6, "returned");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(core)), 300e6, "core balance fell by the draw");
    }

    /// @dev Asserts the exact custom error and its arguments, not a bare revert — a bare
    /// vm.expectRevert() would also pass against an unrelated failure such as an
    /// insufficient-balance revert from SafeERC20.
    function test_drawFloat_revertsAboveMaxDraw() public {
        fundUSDC(lp, 500e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), 500e6);
        core.putFloat(500e6);
        vm.expectRevert(abi.encodeWithSelector(Core.DrawExceedsMax.selector, 600e6, 500e6));
        core.drawFloat(600e6);
        vm.stopPrank();
    }
}
