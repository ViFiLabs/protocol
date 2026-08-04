// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Errors} from "src/utils/Errors.sol";
import {RouterFixtures} from "test/utils/RouterFixtures.sol";

/// @notice The core-only gate on the router's single external callback door.
contract SafeCallbackTest is RouterFixtures {
    function test_unlockCallback_revertsWhenCallerIsNotCore() public {
        vm.expectRevert(Errors.VFR__NotCore.selector);
        productionRouter.unlockCallback("");
    }
}
