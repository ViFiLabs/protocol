// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {GuardedLogic, MovableCore} from "test/utils/UpgradeMocks.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The initializer rules of the base. CoreUpgradeGuard.t.sol drives its upgrade check
contract UUPSLogicTest is Test {
    GuardedLogic internal logic;

    function setUp() public {
        address core = address(new MovableCore(address(this), IPoolManager(makeAddr("poolManager"))));
        logic = new GuardedLogic(core, DataTypes.UpgradeKind.OracleGate);
    }

    function test_constructor_closesTheInitializerOfTheLogic() public {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        logic.initialize();
    }

    function test_initialize_runsOnceBehindAProxy() public {
        address proxy = address(new ERC1967Proxy(address(logic), abi.encodeCall(GuardedLogic.initialize, ())));
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        GuardedLogic(proxy).initialize();
    }
}
