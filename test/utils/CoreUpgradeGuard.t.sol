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
import {
    GuardedLogic,
    MovableCore,
    NoPoolManagerCore,
    NoUpgraderCore,
    UnknownKindLogic
} from "test/utils/UpgradeMocks.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The upgrade guard over a live core and the Base PoolManager. This test contract is the core's upgrader
contract CoreUpgradeGuardTest is ForkFixture, IUnlockCallback {
    DataTypes.UpgradeKind internal constant KIND = DataTypes.UpgradeKind.OracleGate;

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
        // Unset is left out: no logic can be built with it.
        for (uint256 i = 1; i <= last; i++) {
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

    /// @dev A proxy of the right logic answers upgradeId with that logic's kind and core
    function test_checkUpgrade_revertsForAProxyOfMatchingLogic() public {
        address logic = address(new GuardedLogic(address(meta), KIND));
        address next = address(new ERC1967Proxy(logic, abi.encodeCall(GuardedLogic.initialize, ())));
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__DelegatedLogic.selector, logic));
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

    function test_checkLogicId_passesForAnyCaller() public {
        address next = address(new GuardedLogic(address(meta), KIND));
        vm.prank(stranger);
        proxy.checkLogicId(next, KIND);
    }

    function test_checkLogicId_revertsForLogicOfAnotherKind() public {
        address next = address(new GuardedLogic(address(meta), KIND));
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__WrongKind.selector, KIND));
        proxy.checkLogicId(next, DataTypes.UpgradeKind.OracleZk);
    }

    function test_checkLogicId_revertsForLogicOfAnotherCore() public {
        MovableCore other = new MovableCore(address(this), IPoolManager(Addresses.POOL_MANAGER));
        address next = address(new GuardedLogic(address(other), KIND));
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__WrongCore.selector, address(other)));
        proxy.checkLogicId(next, KIND);
    }

    /// @dev The identity check is all that stands in front of a beacon, which has no proxiableUUID to read
    function test_checkLogicId_revertsForAProxyOfMatchingLogic() public {
        address logic = address(new GuardedLogic(address(meta), KIND));
        address next = address(new ERC1967Proxy(logic, abi.encodeCall(GuardedLogic.initialize, ())));
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__DelegatedLogic.selector, logic));
        proxy.checkLogicId(next, KIND);
    }

    function test_constructor_revertsForACoreWithNoPoolManager() public {
        address core = address(new NoPoolManagerCore(address(this)));
        vm.expectRevert(bytes(""));
        new GuardedLogic(core, KIND);
    }

    function test_constructor_revertsForAnAccountWithNoCode() public {
        vm.expectRevert(bytes(""));
        new GuardedLogic(stranger, KIND);
    }

    function test_constructor_revertsForACoreWithNoUpgrader() public {
        NoUpgraderCore core = new NoUpgraderCore(IPoolManager(Addresses.POOL_MANAGER));
        vm.expectRevert(bytes(""));
        new GuardedLogic(address(core), KIND);
    }

    function _proxyFor(address core) internal returns (GuardedLogic) {
        address logic = address(new GuardedLogic(core, KIND));
        return GuardedLogic(address(new ERC1967Proxy(logic, abi.encodeCall(GuardedLogic.initialize, ()))));
    }
}
