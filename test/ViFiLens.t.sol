// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {IViFiLens} from "src/interfaces/IViFiLens.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {CoreStorageHarness} from "test/utils/CoreStorageHarness.sol";
import {Errors} from "src/utils/Errors.sol";
import {Dollars} from "src/utils/Money.sol";

/// @notice Differential suite for the read lens: values enter through the
/// harness's typed storage accessor and leave through the lens getters, so a
/// wrong but plausible decode fails mechanically (issue #38 methodology).
contract ViFiLensTest is Test {
    uint256 internal constant C = 0xCAFE00;
    bytes32 internal constant CCY = keccak256("TTD.v1");

    CoreStorageHarness internal h;
    IViFiLens internal lens;

    function setUp() public {
        h = new CoreStorageHarness();
        lens = new ViFiLens(IViFiCore(address(h)));
    }

    function test_constructor_zeroCoreReverts() public {
        vm.expectRevert(Errors.VFL__ZeroCore.selector);
        new ViFiLens(IViFiCore(address(0)));
    }

    function test_core_returnsBoundCore() public view {
        assertEq(address(lens.core()), address(h));
    }

    function test_version_nonEmpty() public view {
        assertGt(bytes(lens.version()).length, 0);
    }

    function test_float_zeroOnFreshCore() public view {
        assertEq(Dollars.unwrap(lens.float()), 0);
    }

    function test_float_matchesSeededSingleton() public {
        h.seedSingleton();
        assertEq(Dollars.unwrap(lens.float()), C + 0, "aU via lens");
    }
}
