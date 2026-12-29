// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MetaVifi, BUFFER_FLOOR_DIVISOR} from "src/MetaVifi.sol";
import {ICustodian} from "src/interfaces/core/ICustodian.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {LossyAYCAdapter} from "test/AYCEmptyVenue.t.sol";
import {PoolUnlocker} from "test/utils/PoolUnlocker.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The vault's float draw when a venue holds one or two raw units less than the books say. The test
/// contract is the vault.
contract AYCDrawFloatTest is Test {
    MockUSDC internal usdc;
    MetaVifi internal metaVifi;
    LossyAYCAdapter internal venue;

    function setUp() public {
        vm.warp(1_700_000_000);
        usdc = new MockUSDC();
        VifiGovernance governance = new VifiGovernance(
            VifiGovernance.Appointment({
                admin: address(this),
                owner: address(this),
                curator: address(this),
                allocator: address(this),
                guardian: address(this)
            }),
            VifiGovernance.Delays({curator: 0, grant: 0}),
            1 days
        );
        PoolUnlocker pool = new PoolUnlocker();
        metaVifi = MetaVifi(
            CoreProxy.wrap(
                address(
                    new MetaVifi(
                        address(usdc),
                        address(pool),
                        1.5e18,
                        address(governance),
                        7 days,
                        1 days,
                        2_500,
                        MetaVifi.TerminationParams({
                            thetaMinFloor: 0.01e18,
                            thetaMinCeiling: 0.5e18,
                            graceWindow: 7 days,
                            graceWindowFloor: 1 days,
                            graceWindowCeiling: 30 days,
                            pendingLossWindow: 7 days
                        }),
                        address(this)
                    )
                ),
                DataTypes.RampParams({initialBps: 500, stepBps: 500, ceilingBps: 4_000, window: 7 days})
            )
        );
        governance.bindMetaVifi(address(metaVifi));
        metaVifi.setVault(address(this));
        venue = new LossyAYCAdapter(address(metaVifi), address(usdc));
        metaVifi.listAdapter(
            address(venue),
            DataTypes.AdmissionParams(10e6, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        usdc.mint(address(this), 10e6);
        IERC20(address(usdc)).approve(address(metaVifi), type(uint256).max);
        metaVifi.putFloat(10e6);
        // The core keeps one percent of its NAV idle, so the venue takes the float less that floor.
        metaVifi.deployIdle(address(venue), 10e6 - 10e6 / BUFFER_FLOOR_DIVISOR);
    }

    /// @dev A residual of two raw units is above the one-unit dust, so the whole float cannot be drawn.
    function test_drawFloat_twoUnitResidualRefusesTheWholeFloat() public {
        venue.lose(2);
        assertEq(metaVifi.maxDraw(), 10e6 - 2);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DrawExceedsMax.selector, 10e6, 10e6 - 2));
        metaVifi.drawFloat(10e6);
    }

    /// @dev A residual of one raw unit is inside the dust, so the whole float may be drawn and the vault
    /// receives one unit less.
    function test_drawFloat_oneUnitResidualPaysOneLess() public {
        venue.lose(1);
        vm.expectEmit(address(metaVifi));
        emit ICustodian.FloatDrawn(10e6, 0, 10e6 - 1, 0);
        uint256 delivered = metaVifi.drawFloat(10e6);
        assertEq(delivered, 10e6 - 1);
        assertEq(metaVifi.aU(), 0);
        assertEq(usdc.balanceOf(address(this)), 10e6 - 1);
    }

    /// @dev A draw below the float uses no tolerance and is paid in full.
    function test_drawFloat_oneUnitResidualSmallDrawPaysFull() public {
        venue.lose(1);
        vm.expectEmit(address(metaVifi));
        emit ICustodian.FloatDrawn(5e6, 0, 5e6, 0);
        uint256 delivered = metaVifi.drawFloat(5e6);
        assertEq(delivered, 5e6);
        assertEq(metaVifi.aU(), 5e6);
    }
}
