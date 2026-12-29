// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {Test} from "@forge-std/Test.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice Exposes the deploy helper's internal read, so that a test can expect its revert
contract PendingLossWindowReader {
    function read(string calldata toml) external pure returns (uint256) {
        return Deploy.resolvePendingLossWindow(toml);
    }
}

/// @notice The pending-loss window as the deploy reads it and as the core's constructor ranges it. The window is a
/// constructor immutable under a compiled range of one to thirty days: config may tighten the range and never
/// loosen it, and no role can change the value afterwards. Needs no fork
contract PendingLossWindowConfigTest is Test {
    uint256 internal constant FLOOR = 1 days;
    uint256 internal constant CEILING = 30 days;
    // The error is written as a signature, so that the suite compiles against the code before it.
    bytes4 internal constant OUT_OF_RANGE =
        bytes4(keccak256("Core__PendingLossWindowOutOfRange(uint256,uint256,uint256)"));

    // Any account with code: the constructor refuses a governance with none, and reads nothing else from it
    address internal gov = address(this);
    PendingLossWindowReader internal reader = new PendingLossWindowReader();

    function _deploy(uint256 window) internal returns (MetaVifi) {
        return MetaVifi(
            CoreProxy.wrap(
                address(_implementation(window)),
                DataTypes.RampParams({initialBps: 500, stepBps: 500, ceilingBps: 4_000, window: 7 days})
            )
        );
    }

    function _implementation(uint256 window) internal returns (MetaVifi) {
        return new MetaVifi(
            makeAddr("usdc"),
            makeAddr("poolManager"),
            1e18,
            gov,
            7 days,
            1 days,
            2_500,
            MetaVifi.TerminationParams({
                thetaMinFloor: 0.01e18,
                thetaMinCeiling: 0.5e18,
                graceWindow: 7 days,
                graceWindowFloor: 1 days,
                graceWindowCeiling: 30 days,
                pendingLossWindow: window
            }),
            address(this)
        );
    }

    /// @dev The window has no getter: the core keeps it when its code matches a build with the same window and
    /// differs from a build with another
    function _assertKeeps(uint256 window, string memory what) internal {
        address core = address(_deploy(window));
        assertTrue(CoreProxy.runsLike(core, address(_implementation(window))), what);
        uint256 other = window == FLOOR ? CEILING : FLOOR;
        assertFalse(CoreProxy.runsLike(core, address(_implementation(other))), what);
    }

    function _refused(uint256 window) internal {
        vm.expectRevert(abi.encodeWithSelector(OUT_OF_RANGE, window, FLOOR, CEILING));
        _implementation(window);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  The constructor's compiled range           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    // Zero is what a mistyped value can be: a window of zero would close a currency at the first raise that
    // leaves a remainder
    function test_constructor_refusesAZeroWindow() public {
        _refused(0);
    }

    function test_constructor_refusesAWindowBelowTheFloor() public {
        _refused(FLOOR - 1);
    }

    function test_constructor_refusesAWindowAboveTheCeiling() public {
        _refused(CEILING + 1);
    }

    function test_constructor_refusesTheLargestValue() public {
        _refused(type(uint256).max);
    }

    function test_constructor_takesBothEndsOfTheRangeAndKeepsTheWindow() public {
        _assertKeeps(FLOOR, "the floor deploys");
        _assertKeeps(CEILING, "the ceiling deploys");
        _assertKeeps(7 days, "the committed value deploys");
    }

    function test_fuzz_constructor_acceptsExactlyTheCompiledRange(uint256 window) public {
        if (window < FLOOR || window > CEILING) {
            _refused(window);
        } else {
            _assertKeeps(window, "inside the range the window is kept");
        }
    }

    // A fresh core has no record
    function test_constructor_startsWithNoRecord() public {
        assertEq(_deploy(7 days).pendingLossSince(), 0, "nothing is pending at deployment");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    What the deploy reads                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    // The committed config sets seven days, and that sits inside the range the core compiles
    function test_config_theCommittedWindowIsSevenDaysAndInsideTheCompiledRange() public view {
        string memory config = vm.readFile("config.toml");
        uint256 window = Deploy.resolvePendingLossWindow(config);
        assertEq(window, 7 days, "seven days, as ruled");
        assertGe(window, FLOOR, "not below the compiled floor");
        assertLe(window, CEILING, "not above the compiled ceiling");
    }

    // The window reaches the constructor through the termination bundle the deploy builds
    function test_config_theTerminationBundleCarriesTheWindow() public view {
        string memory config = vm.readFile("config.toml");
        assertEq(Deploy.resolveTermination(config).pendingLossWindow, 7 days, "the bundle carries the window");
    }

    // The key is read from [governance.windows] and from nowhere else
    function test_config_readsTheKeyFromTheWindowsTableOnly() public {
        string memory right = "[governance.windows]\npending_loss_window = 86400\n";
        assertEq(reader.read(right), 1 days, "read from [governance.windows]");

        string memory wrong = "[termination]\npending_loss_window = 86400\n[governance.windows]\npause_max = 604800\n";
        _assertReadFails(wrong);
    }

    // A config that dropped the key cannot deploy: the deploy script's read fails
    function test_config_aMissingKeyFailsTheRead() public {
        _assertReadFails("[governance.windows]\npause_max = 604800\n");
    }

    function _assertReadFails(string memory toml) internal {
        vm.expectRevert(
            abi.encodeWithSignature(
                "CheatcodeError(string)",
                'vm.parseTomlString: path ".governance.windows.pending_loss_window" must return exactly one JSON value'
            )
        );
        reader.read(toml);
    }

    // A value outside the range, from config, is refused at deployment, whichever side it is on
    function test_config_aValueOutsideTheRangeCannotDeploy() public {
        _refused(Deploy.resolvePendingLossWindow("[governance.windows]\npending_loss_window = 3600\n"));
        _refused(Deploy.resolvePendingLossWindow("[governance.windows]\npending_loss_window = 3456000\n"));
    }
}
