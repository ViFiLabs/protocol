// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "test/ForkFixture.sol";
import {CoreProxy} from "test/utils/CoreProxy.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts/proxy/utils/UUPSUpgradeable.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ICoreUpgrade} from "src/interfaces/core/ICoreUpgrade.sol";
import {Errors} from "src/utils/Errors.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @dev UUPS logic that answers proxiableUUID and names no upgrader
contract LogicWithoutUpgrader is UUPSUpgradeable {
    function _authorizeUpgrade(address) internal override {}
}

/// @dev The first step of an upgrader move: the same upgrader, and no check of the next one
contract UpgraderMoveStep is UUPSUpgradeable {
    address public immutable upgrader;

    constructor(address upgrader_) {
        upgrader = upgrader_;
    }

    function _authorizeUpgrade(address) internal view override {
        require(msg.sender == upgrader, "UpgraderMoveStep: not the upgrader");
    }
}

/// @notice The core behind its proxy: who can replace the logic contract, when, and what survives it. This test
/// contract is the upgrader, except in the timelock tests
contract CoreUpgradeTest is ForkFixture, IUnlockCallback {
    uint256 internal constant SHORTER_PAUSE_MAX = 6 days;
    uint256 internal constant SHORTEST_PAUSE_MAX = 5 days;
    uint256 internal constant FLOAT = 1_000e6;
    uint256 internal constant DELAY = 7 days;

    MetaVifi internal meta;
    address internal ownerSafe = makeAddr("ownerSafe");
    address internal guardianSafe = makeAddr("guardianSafe");
    address internal stranger = makeAddr("stranger");

    // What the unlock callback calls, set by the test that needs it
    address internal inLockImplementation;

    function setUp() public override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Start state                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_initialize_runsOnlyOnce() public {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        meta.initialize(_rampParams());
    }

    function test_initialize_isRefusedOnTheImplementation() public {
        MetaVifi implementation = MetaVifi(CoreProxy.implementationOf(address(meta)));
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        implementation.initialize(_rampParams());
    }

    function test_upgradeToAndCall_isRefusedOnTheImplementation() public {
        MetaVifi implementation = MetaVifi(CoreProxy.implementationOf(address(meta)));
        address next = address(_implementation(SHORTER_PAUSE_MAX, address(this)));
        vm.expectRevert(UUPSUpgradeable.UUPSUnauthorizedCallContext.selector);
        implementation.upgradeToAndCall(next, "");
    }

    function test_constructor_refusesAnUpgraderWithNoCode() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UpgraderHasNoCode.selector, stranger));
        _implementation(PAUSE_MAX, stranger);
    }

    function test_extsload_readsTheCoreStorage() public {
        _fund(meta);
        assertEq(uint256(meta.extsload(bytes32(0))), FLOAT, "aU is the first slot");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Who can upgrade                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_upgradeToAndCall_keepsStateAndRunsTheNewCode() public {
        _fund(meta);
        meta.pause(true, bytes32(0), 1 days);
        uint256 until = meta.pausedUntil();
        address next = address(_implementation(SHORTER_PAUSE_MAX, address(this)));

        meta.upgradeToAndCall(next, "");

        assertEq(CoreProxy.implementationOf(address(meta)), next, "the proxy points at the new logic");
        assertEq(meta.aU(), FLOAT, "the float survives");
        assertEq(meta.pausedUntil(), until, "the pause survives");
        assertEq(meta.upgrader(), address(this), "the upgrader is unchanged");
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__PauseDurationExceedsMax.selector, PAUSE_MAX, SHORTER_PAUSE_MAX)
        );
        meta.pause(true, bytes32(0), PAUSE_MAX);
    }

    function test_upgradeToAndCall_refusesAGovernanceRoleThatIsNotTheUpgrader() public {
        governance.grantRole(governance.ADMIN_ROLE(), stranger, 0);
        governance.grantRole(governance.OWNER_ROLE(), stranger, 0);
        governance.grantRole(governance.GUARDIAN_ROLE(), stranger, 0);
        address next = address(_implementation(SHORTER_PAUSE_MAX, address(this)));

        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.Core__NotAuthorized.selector, stranger, UUPSUpgradeable.upgradeToAndCall.selector
            )
        );
        meta.upgradeToAndCall(next, "");
    }

    function test_lockUpgrades_refusesAnyoneButTheUpgrader() public {
        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, stranger, MetaVifi.lockUpgrades.selector)
        );
        meta.lockUpgrades();
        assertFalse(meta.upgradesLocked(), "still open");
    }

    function test_lockUpgrades_refusesEveryLaterUpgrade() public {
        address next = address(_implementation(SHORTER_PAUSE_MAX, address(this)));
        vm.expectEmit(address(meta));
        emit ICoreUpgrade.UpgradesLocked();
        meta.lockUpgrades();
        assertTrue(meta.upgradesLocked(), "locked");

        vm.expectRevert(Errors.Core__UpgradesLocked.selector);
        meta.upgradeToAndCall(next, "");
        vm.expectRevert(Errors.Core__UpgradesLocked.selector);
        meta.lockUpgrades();
    }

    function test_upgradeToAndCall_isRefusedInsideAV4Lock() public {
        inLockImplementation = address(_implementation(SHORTER_PAUSE_MAX, address(this)));
        vm.expectRevert(Errors.Core__UpgradeDuringLock.selector);
        IPoolManager(Addresses.POOL_MANAGER).unlock("");
    }

    function unlockCallback(bytes calldata) external returns (bytes memory) {
        meta.upgradeToAndCall(inLockImplementation, "");
        return "";
    }

    function test_upgradeToAndCall_refusesACallBackIntoItself() public {
        address next = address(_implementation(SHORTER_PAUSE_MAX, address(this)));
        bytes memory again = abi.encodeCall(meta.upgradeToAndCall, (next, ""));
        vm.expectRevert(ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
        meta.upgradeToAndCall(next, again);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Through the timelock                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_timelock_runsAnUpgradeOnlyAfterTheDelay() public {
        (TimelockController timelock, MetaVifi core) = _timelockedCore();
        address next = address(_implementation(SHORTER_PAUSE_MAX, address(timelock)));
        bytes memory data = abi.encodeCall(core.upgradeToAndCall, (next, ""));

        vm.prank(ownerSafe);
        timelock.schedule(address(core), 0, data, bytes32(0), bytes32(0), DELAY);

        vm.warp(block.timestamp + DELAY - 1);
        vm.prank(guardianSafe);
        vm.expectPartialRevert(TimelockController.TimelockUnexpectedOperationState.selector);
        timelock.execute(address(core), 0, data, bytes32(0), bytes32(0));

        vm.warp(block.timestamp + 1);
        vm.prank(guardianSafe);
        timelock.execute(address(core), 0, data, bytes32(0), bytes32(0));
        assertEq(CoreProxy.implementationOf(address(core)), next, "upgraded");
    }

    function test_timelock_theGuardianCancelsAQueuedUpgrade() public {
        (TimelockController timelock, MetaVifi core) = _timelockedCore();
        address before = CoreProxy.implementationOf(address(core));
        address next = address(_implementation(SHORTER_PAUSE_MAX, address(timelock)));
        bytes memory data = abi.encodeCall(core.upgradeToAndCall, (next, ""));

        vm.prank(ownerSafe);
        timelock.schedule(address(core), 0, data, bytes32(0), bytes32(0), DELAY);
        bytes32 operation = timelock.hashOperation(address(core), 0, data, bytes32(0), bytes32(0));
        vm.prank(guardianSafe);
        timelock.cancel(operation);

        vm.warp(block.timestamp + DELAY);
        vm.prank(guardianSafe);
        vm.expectPartialRevert(TimelockController.TimelockUnexpectedOperationState.selector);
        timelock.execute(address(core), 0, data, bytes32(0), bytes32(0));
        assertEq(CoreProxy.implementationOf(address(core)), before, "unchanged");
    }

    function test_timelock_neitherSafeCanDoTheOtherSafesStep() public {
        (TimelockController timelock, MetaVifi core) = _timelockedCore();
        bytes memory data = abi.encodeCall(core.lockUpgrades, ());

        vm.prank(guardianSafe);
        vm.expectPartialRevert(IAccessControl.AccessControlUnauthorizedAccount.selector);
        timelock.schedule(address(core), 0, data, bytes32(0), bytes32(0), DELAY);

        vm.prank(ownerSafe);
        timelock.schedule(address(core), 0, data, bytes32(0), bytes32(0), DELAY);
        vm.warp(block.timestamp + DELAY);
        vm.prank(ownerSafe);
        vm.expectPartialRevert(IAccessControl.AccessControlUnauthorizedAccount.selector);
        timelock.execute(address(core), 0, data, bytes32(0), bytes32(0));

        vm.prank(ownerSafe);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, ownerSafe, MetaVifi.lockUpgrades.selector)
        );
        core.lockUpgrades();

        vm.prank(guardianSafe);
        timelock.execute(address(core), 0, data, bytes32(0), bytes32(0));
        assertTrue(core.upgradesLocked(), "the two Safes together lock it");
    }

    /// @dev The second upgrade runs through the logic contract the first one installed, so it proves that logic can
    /// still be replaced by the timelock
    function test_timelock_runsASecondUpgradeThroughTheLogicTheFirstOneInstalled() public {
        (TimelockController timelock, MetaVifi core) = _timelockedCore();
        _fund(core);
        address second = address(_implementation(SHORTER_PAUSE_MAX, address(timelock)));
        _upgradeThroughTimelock(timelock, core, second);
        address third = address(_implementation(SHORTEST_PAUSE_MAX, address(timelock)));
        _upgradeThroughTimelock(timelock, core, third);

        assertEq(CoreProxy.implementationOf(address(core)), third, "the second hop ran");
        assertEq(core.upgrader(), address(timelock), "the timelock can still upgrade");
        assertEq(core.aU(), FLOAT, "the float survives both");
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__PauseDurationExceedsMax.selector, SHORTER_PAUSE_MAX, SHORTEST_PAUSE_MAX)
        );
        core.pause(true, bytes32(0), SHORTER_PAUSE_MAX);
    }

    function test_timelock_aLogicBuiltWithAnotherUpgraderIsRefusedAtTheExecute() public {
        (TimelockController timelock, MetaVifi core) = _timelockedCore();
        address before = CoreProxy.implementationOf(address(core));
        address next = address(_implementation(SHORTER_PAUSE_MAX, Addresses.USDC));
        bytes memory data = abi.encodeCall(core.upgradeToAndCall, (next, ""));
        vm.prank(ownerSafe);
        timelock.schedule(address(core), 0, data, bytes32(0), bytes32(0), DELAY);
        vm.warp(vm.getBlockTimestamp() + DELAY);

        vm.prank(guardianSafe);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UpgraderChanged.selector, Addresses.USDC));
        timelock.execute(address(core), 0, data, bytes32(0), bytes32(0));

        assertEq(CoreProxy.implementationOf(address(core)), before, "unchanged");
        address right = address(_implementation(SHORTEST_PAUSE_MAX, address(timelock)));
        _upgradeThroughTimelock(timelock, core, right);
        assertEq(CoreProxy.implementationOf(address(core)), right, "the core can still be upgraded");
    }

    function test_upgradeToAndCall_refusesALogicThatNamesNoUpgrader() public {
        address before = CoreProxy.implementationOf(address(meta));
        address next = address(new LogicWithoutUpgrader());
        vm.expectRevert(bytes(""));
        meta.upgradeToAndCall(next, "");
        assertEq(CoreProxy.implementationOf(address(meta)), before, "unchanged");
    }

    /// @dev The compare lives in the running logic, so a planned move first installs logic that leaves it out. One
    /// batch holds both calls, so they wait one delay
    function test_timelock_movesTheUpgraderInOneBatch() public {
        (TimelockController timelock, MetaVifi core) = _timelockedCore();
        _fund(core);
        address nextUpgrader = address(Deploy.upgradeTimelock(DELAY, ownerSafe, guardianSafe, address(this)));
        address first = address(new UpgraderMoveStep(address(timelock)));
        address moved = address(_implementation(SHORTER_PAUSE_MAX, nextUpgrader));

        address[] memory targets = new address[](2);
        (targets[0], targets[1]) = (address(core), address(core));
        bytes[] memory calls = new bytes[](2);
        calls[0] = abi.encodeCall(core.upgradeToAndCall, (first, ""));
        calls[1] = abi.encodeCall(core.upgradeToAndCall, (moved, ""));
        vm.prank(ownerSafe);
        timelock.scheduleBatch(targets, new uint256[](2), calls, bytes32(0), bytes32(0), DELAY);
        vm.warp(vm.getBlockTimestamp() + DELAY);
        vm.prank(guardianSafe);
        timelock.executeBatch(targets, new uint256[](2), calls, bytes32(0), bytes32(0));

        assertEq(CoreProxy.implementationOf(address(core)), moved, "the second logic runs");
        assertEq(core.upgrader(), nextUpgrader, "moved");
        assertEq(core.aU(), FLOAT, "the float survives");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            Helpers                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The float is real state in the first slot: the vault puts USDC in
    function _fund(MetaVifi core) internal {
        core.setVault(lp);
        fundUSDC(lp, FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), FLOAT);
        core.putFloat(FLOAT);
        vm.stopPrank();
    }

    /// @dev Kept out of line so that each caller stays inside the compiler's stack limit
    function _implementation(uint256 pauseMax, address upgrader_) internal returns (MetaVifi) {
        return new MetaVifi(
            Addresses.USDC,
            Addresses.POOL_MANAGER,
            RR_MAX,
            address(governance),
            pauseMax,
            DEFEND_WINDOW,
            DEFEND_CAP_BPS,
            _terminationParams(),
            upgrader_
        );
    }

    function _upgradeThroughTimelock(TimelockController timelock, MetaVifi core, address next) internal {
        bytes memory data = abi.encodeCall(core.upgradeToAndCall, (next, ""));
        vm.prank(ownerSafe);
        timelock.schedule(address(core), 0, data, bytes32(0), bytes32(0), DELAY);
        vm.warp(vm.getBlockTimestamp() + DELAY);
        vm.prank(guardianSafe);
        timelock.execute(address(core), 0, data, bytes32(0), bytes32(0));
    }

    /// @dev A core whose upgrader is the timelock the deploy builds, with this contract as the deploy key
    function _timelockedCore() internal returns (TimelockController timelock, MetaVifi core) {
        timelock = Deploy.upgradeTimelock(DELAY, ownerSafe, guardianSafe, address(this));
        address implementation = address(_implementation(PAUSE_MAX, address(timelock)));
        core = MetaVifi(CoreProxy.wrap(implementation, _rampParams()));
    }
}
