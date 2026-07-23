// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {SSAMM} from "src/libraries/SSAMM.sol";
import {Errors} from "src/utils/Errors.sol";

contract SSAMMTest is Test {
    function test_computeD_revertsUnimplemented() public {
        vm.expectRevert(Errors.SSAMM__NotImplemented.selector);
        SSAMM.computeD(0, 0, 0);
    }
}
