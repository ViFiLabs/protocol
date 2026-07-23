// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {VARQ} from "src/libraries/VARQ.sol";
import {Errors} from "src/utils/Errors.sol";

contract VARQTest is Test {
    function test_optimalR_revertsUnimplemented() public {
        vm.expectRevert(Errors.VARQ__NotImplemented.selector);
        VARQ.optimalR(0, 0, 0, 0);
    }

    function test_sqrt_revertsUnimplemented() public {
        vm.expectRevert(Errors.VARQ__NotImplemented.selector);
        VARQ.sqrt(0);
    }
}
