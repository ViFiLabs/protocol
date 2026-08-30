// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {ViFiCore} from "src/ViFiCore.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {MockOracleGate} from "src/mocks/MockOracleGate.sol";
import {LockHarness} from "test/utils/LockHarness.sol";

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

    ViFiCore internal deployedCore;
    ViFiRouter internal deployedRouter;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Setup ladder                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Rung 1: a bare core bound to `GOVERNANCE`, nothing else wired.
    function deployFreshCore() internal {
        deployedCore = new ViFiCore(GOVERNANCE, TEST_USDC);
        vm.label(address(deployedCore), "ViFiCore");
        vm.label(GOVERNANCE, "governance");
    }

    /// @dev Rung 2: the core plus its first-party settlement router.
    function deployCoreAndPeriphery() internal {
        deployFreshCore();
        deployedRouter = new ViFiRouter(IViFiCore(address(deployedCore)), TEST_USDC);
        vm.label(address(deployedRouter), "ViFiRouter");
        vm.label(TEST_USDC, "USDC");
    }

    /// @dev Rung for tests that need the real lock, callback, and settlement paths.
    function deployLockHarness(address usdc) internal returns (LockHarness lockCore) {
        lockCore = new LockHarness(usdc);
        vm.label(address(lockCore), "LockHarness");
    }

    /// @dev Registers one test currency through the production genesis door.
    function registerTestCurrency(
        LockHarness lockCore,
        bytes32 ccy,
        address wrapper,
        uint256 openingRate,
        uint256 iR,
        uint256 uVifi
    ) internal returns (MockOracleGate openingGate, address fiatProxy) {
        openingGate = new MockOracleGate();
        openingGate.setNextRate(openingRate);
        fiatProxy = lockCore.registerTestCurrency(ccy, wrapper, address(openingGate), iR, uVifi);
    }

    /// @dev Common equilibrium arm: the opening oracle rate is also the reference rate.
    function registerTestCurrency(
        LockHarness lockCore,
        bytes32 ccy,
        address wrapper,
        uint256 openingRate,
        uint256 uVifi
    ) internal returns (MockOracleGate openingGate, address fiatProxy) {
        return registerTestCurrency(lockCore, ccy, wrapper, openingRate, openingRate, uVifi);
    }
}
