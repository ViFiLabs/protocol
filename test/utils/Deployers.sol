// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {ViFiCore} from "src/ViFiCore.sol";

/// @notice Shared harness: canonical constants plus a ladder of setup functions.
/// @dev Inherit this and call the lowest rung that reaches a working system for your test.
/// Today the ladder has one rung, because the core is all that exists. As periphery lands, add
/// rungs ON TOP (`deployCoreAndPeriphery` -> `deployMintAndApprove` ->
/// `deployEverythingWithLiquidity`), each building on the one below, so no test has to assemble a
/// system by hand.
abstract contract Deployers is Test {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Constant Variables                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Canonical governance address for tests, labelled in traces by the ladder.
    address internal constant GOVERNANCE = address(0xBEEF);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      State variables                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    ViFiCore internal core;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Setup ladder                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Rung 1: a bare core bound to `GOVERNANCE`, nothing else wired.
    function deployFreshCore() internal {
        core = new ViFiCore(GOVERNANCE);
        vm.label(address(core), "ViFiCore");
        vm.label(GOVERNANCE, "governance");
    }
}
