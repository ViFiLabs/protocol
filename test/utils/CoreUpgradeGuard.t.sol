// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts/proxy/utils/UUPSUpgradeable.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {CoreProxy} from "test/utils/CoreProxy.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {IUpgradeId} from "src/interfaces/IUpgradeId.sol";
import {CoreUpgradeGuard} from "src/utils/CoreUpgradeGuard.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @dev Test-only logic behind a proxy that runs the guard as an upgradeable contract around the core does
contract GuardedLogic is UUPSUpgradeable, CoreUpgradeGuard, IUpgradeId {
    DataTypes.UpgradeKind internal immutable i_kind;

    constructor(address core, DataTypes.UpgradeKind kind) CoreUpgradeGuard(core) {
        i_kind = kind;
    }

    /// @dev The proxy refuses empty call data, and there is no state to write
    function initialize() external {}

    /// @dev The identity check alone, as a contract runs it on the first logic it takes
    function checkUpgradeId(address next, DataTypes.UpgradeKind kind) external view {
        _checkUpgradeId(next, kind);
    }

    function upgradeId() external view returns (DataTypes.UpgradeKind, address) {
        return (i_kind, i_core);
    }

    function _authorizeUpgrade(address next) internal view override {
        _checkUpgrade(next, i_kind);
    }
}

/// @dev Test-only core whose upgrader can be moved
contract MovableCore {
    address public upgrader;
    IPoolManager public immutable poolManager;

    constructor(address upgrader_, IPoolManager poolManager_) {
        upgrader = upgrader_;
        poolManager = poolManager_;
    }

    function move(address next) external {
        upgrader = next;
    }
}

/// @dev Adversarial logic: it answers upgradeId with an ordinal no kind has
contract UnknownKindLogic {
    address internal immutable i_core;

    constructor(address core) {
        i_core = core;
    }

    function upgradeId() external view returns (uint256, address) {
        return (uint256(type(DataTypes.UpgradeKind).max) + 1, i_core);
    }
}

/// @notice The upgrade guard over a live core and the Base PoolManager. This test contract is the core's upgrader
contract CoreUpgradeGuardTest is ForkFixture, IUnlockCallback {
    DataTypes.UpgradeKind internal constant KIND = DataTypes.UpgradeKind.Keeper;

    MetaVifi internal meta;
    GuardedLogic internal proxy;
    address internal stranger = makeAddr("stranger");

    function setUp() public override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        proxy = _proxyFor(address(meta));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       The whole check                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_checkUpgrade_passesForTheUpgraderWithNoLockAndMatchingLogic() public {
        address next = address(new GuardedLogic(address(meta), KIND));
        proxy.upgradeToAndCall(next, "");
        assertEq(CoreProxy.implementationOf(address(proxy)), next, "the proxy runs the new logic");
    }

    function test_checkUpgrade_revertsForAnotherCaller() public {
        address next = address(new GuardedLogic(address(meta), KIND));
        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.Upgrade__NotAuthorized.selector, stranger, UUPSUpgradeable.upgradeToAndCall.selector
            )
        );
        proxy.upgradeToAndCall(next, "");
    }

    function test_checkUpgrade_revertsInsideAnOpenLock() public {
        address next = address(new GuardedLogic(address(meta), KIND));
        vm.expectRevert(Errors.Upgrade__DuringLock.selector);
        IPoolManager(Addresses.POOL_MANAGER).unlock(abi.encode(next));
    }

    /// @dev The upgrader's call, made with the PoolManager unlocked
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        proxy.upgradeToAndCall(abi.decode(data, (address)), "");
        return "";
    }

    function test_checkUpgrade_revertsForLogicOfEveryOtherKind() public {
        uint256 last = uint256(type(DataTypes.UpgradeKind).max);
        for (uint256 i = 0; i <= last; i++) {
            DataTypes.UpgradeKind other = DataTypes.UpgradeKind(i);
            if (other == KIND) continue;
            address next = address(new GuardedLogic(address(meta), other));
            vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__WrongKind.selector, other));
            proxy.upgradeToAndCall(next, "");
        }
    }

    function test_checkUpgrade_revertsForLogicOfAnotherCore() public {
        MetaVifi other = _deployGovernedCore(RR_MAX);
        address next = address(new GuardedLogic(address(other), KIND));
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__WrongCore.selector, address(other)));
        proxy.upgradeToAndCall(next, "");
    }

    /// @dev The core's logic has no upgradeId, and an account with no code answers nothing
    function test_checkUpgrade_revertsForLogicWithNoUpgradeId() public {
        address coreLogic = CoreProxy.implementationOf(address(meta));
        vm.expectRevert(bytes(""));
        proxy.upgradeToAndCall(coreLogic, "");

        vm.expectRevert(bytes(""));
        proxy.upgradeToAndCall(stranger, "");
    }

    function test_checkUpgrade_revertsForLogicWithAnUnknownKind() public {
        address next = address(new UnknownKindLogic(address(meta)));
        vm.expectRevert(bytes(""));
        proxy.upgradeToAndCall(next, "");
    }

    function test_checkUpgrade_readsTheUpgraderAtEachCall() public {
        MovableCore core = new MovableCore(address(this), IPoolManager(Addresses.POOL_MANAGER));
        GuardedLogic moved = _proxyFor(address(core));
        address next = address(new GuardedLogic(address(core), KIND));
        core.move(stranger);

        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.Upgrade__NotAuthorized.selector, address(this), UUPSUpgradeable.upgradeToAndCall.selector
            )
        );
        moved.upgradeToAndCall(next, "");

        vm.prank(stranger);
        moved.upgradeToAndCall(next, "");
        assertEq(CoreProxy.implementationOf(address(moved)), next, "the new upgrader upgrades");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The identity check alone                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_checkUpgradeId_passesForAnyCaller() public {
        address next = address(new GuardedLogic(address(meta), KIND));
        vm.prank(stranger);
        proxy.checkUpgradeId(next, KIND);
    }

    function test_checkUpgradeId_revertsForLogicOfAnotherKind() public {
        address next = address(new GuardedLogic(address(meta), KIND));
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__WrongKind.selector, KIND));
        proxy.checkUpgradeId(next, DataTypes.UpgradeKind.Factory);
    }

    function test_checkUpgradeId_revertsForLogicOfAnotherCore() public {
        MovableCore other = new MovableCore(address(this), IPoolManager(Addresses.POOL_MANAGER));
        address next = address(new GuardedLogic(address(other), KIND));
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__WrongCore.selector, address(other)));
        proxy.checkUpgradeId(next, KIND);
    }

    function test_constructor_revertsForACoreWithNoPoolManager() public {
        vm.expectRevert(bytes(""));
        new GuardedLogic(stranger, KIND);
    }

    function _proxyFor(address core) internal returns (GuardedLogic) {
        address logic = address(new GuardedLogic(core, KIND));
        return GuardedLogic(address(new ERC1967Proxy(logic, abi.encodeCall(GuardedLogic.initialize, ()))));
    }
}
