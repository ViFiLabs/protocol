// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {MovableCore, PlainLogic} from "test/utils/UpgradeMocks.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

contract LogicIdTest is Test {
    address internal core;

    function setUp() public {
        core = address(new MovableCore(address(this), IPoolManager(makeAddr("poolManager"))));
    }

    function test_upgradeId_answersItsKindItsCoreAndItsOwnAddress() public {
        uint256 last = uint256(type(DataTypes.UpgradeKind).max);
        for (uint256 i = 1; i <= last; i++) {
            PlainLogic logic = new PlainLogic(core, DataTypes.UpgradeKind(i));
            (DataTypes.UpgradeKind kind, address named, address self) = logic.upgradeId();
            assertEq(uint256(kind), i, "kind");
            assertEq(named, core, "core");
            assertEq(self, address(logic), "logic");
        }
    }

    /// @dev A minimal proxy runs the logic's code by delegation, as every proxy does
    function test_upgradeId_throughAProxyNamesTheLogic() public {
        PlainLogic logic = new PlainLogic(core, DataTypes.UpgradeKind.VARQHook);
        (,, address self) = PlainLogic(Clones.clone(address(logic))).upgradeId();
        assertEq(self, address(logic), "logic");
    }

    /// @dev The base closes the initializer, so logic that a beacon holds has nothing to remember
    function test_constructor_closesTheInitializerOfTheLogic() public {
        PlainLogic logic = new PlainLogic(core, DataTypes.UpgradeKind.VARQHook);
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        logic.initialize();
    }

    /// @dev A proxy's own storage stays open
    function test_initialize_runsOnceThroughAProxy() public {
        PlainLogic logic = new PlainLogic(core, DataTypes.UpgradeKind.VARQHook);
        PlainLogic proxy = PlainLogic(Clones.clone(address(logic)));
        proxy.initialize();
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        proxy.initialize();
    }

    function test_constructor_revertsWithNoKind() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.Upgrade__WrongKind.selector, DataTypes.UpgradeKind.Unset));
        new PlainLogic(core, DataTypes.UpgradeKind.Unset);
    }
}
