// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {IViFiLens} from "src/interfaces/IViFiLens.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Constructor bindings for the read lens.
contract ViFiLensStorageTest is Test {
    function test_constructor_zeroCoreReverts() public {
        vm.expectRevert(Errors.VFL__ZeroCore.selector);
        new ViFiLens(IViFiCore(address(0)));
    }
}
