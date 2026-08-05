// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {ViFiCore} from "src/ViFiCore.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";

/// @notice Shared harness: canonical constants plus a ladder of setup functions.
/// @dev Inherit this and call the lowest rung that reaches a working system for your test.
/// Add future rungs ON TOP (`deployCoreAndPeriphery` -> `deployMintAndApprove` ->
/// `deployEverythingWithLiquidity`), each building on the one below, so no test has to assemble a
/// system by hand.
abstract contract Deployers is Test {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Constant Variables                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Canonical governance address for tests, labelled in traces by the ladder.
    address internal constant GOVERNANCE = address(0xBEEF);
    address internal constant TEST_USDC = address(0xA0);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      State variables                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    ViFiCore internal core;
    ViFiRouter internal router;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Setup ladder                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Rung 1: a bare core bound to `GOVERNANCE`, nothing else wired.
    function deployFreshCore() internal {
        core = new ViFiCore(GOVERNANCE, TEST_USDC);
        vm.label(address(core), "ViFiCore");
        vm.label(GOVERNANCE, "governance");
    }

    /// @dev Rung 2: the core plus its first-party settlement router.
    function deployCoreAndPeriphery() internal {
        deployFreshCore();
        router = new ViFiRouter(IViFiCore(address(core)), TEST_USDC);
        vm.label(address(router), "ViFiRouter");
        vm.label(TEST_USDC, "USDC");
    }
}
