// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN} from "src/interfaces/IBaseAYCAdapter.sol";
import {Test} from "@forge-std/Test.sol";
import {Vm} from "@forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {AycLibHarness} from "test/utils/AycLibHarness.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";

/// @notice The event a delisting emits for the sweep of what the venue still held
contract AycLibSweepTest is Test {
    uint256 internal constant CAP = 100e6;

    AdapterAssetMock internal asset;
    AycLibHarness internal core;
    FaultyAYCAdapter internal first;

    function setUp() public {
        asset = new AdapterAssetMock();
        core = new AycLibHarness(IERC20(address(asset)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
        first = new FaultyAYCAdapter(address(core), address(asset));
        asset.mint(address(core), 200e6);
        core.listAdapter(
            address(first), DataTypes.AdmissionParams(CAP, 2_000, 21 days, 7 days, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN)
        );
        core.deployIdle(address(first), CAP);
    }

    /// @dev Pulls the whole counted value at the ceiling, which leaves 30e6 in the venue
    function _emptyAtTheCeiling() internal {
        asset.mint(address(first), 50e6);
        core.fund(220e6);
        assertEq(first.principal(), 0);
        assertEq(asset.balanceOf(address(first)), 30e6);
    }

    function test_delistAdapter_emitsTheAmountTheSweepPaid() public {
        _emptyAtTheCeiling();
        vm.expectEmit(true, false, false, true, address(core));
        emit IAYCRegistry.AdapterSwept(address(first), 30e6);
        core.delistAdapter(address(first));
    }

    function test_delistAdapter_emitsZeroForAVenueThatHoldsNothing() public {
        core.fund(200e6);
        assertEq(asset.balanceOf(address(first)), 0);
        vm.expectEmit(true, false, false, true, address(core));
        emit IAYCRegistry.AdapterSwept(address(first), 0);
        core.delistAdapter(address(first));
    }

    /// @dev The amount is the core's own balance change, so a venue that pays less than it holds is
    /// reported at what arrived
    function test_delistAdapter_emitsWhatTheCoreReceivedFromAShortVenue() public {
        _emptyAtTheCeiling();
        first.setSweepShortBy(2);
        vm.expectEmit(true, false, false, true, address(core));
        emit IAYCRegistry.AdapterSwept(address(first), 30e6 - 2);
        core.delistAdapter(address(first));
    }

    function test_delistAdapter_emitsTheSweepAfterTheDelisting() public {
        _emptyAtTheCeiling();
        vm.recordLogs();
        core.delistAdapter(address(first));
        Vm.Log[] memory logs = vm.getRecordedLogs();

        bytes32[] memory fromCore = new bytes32[](logs.length);
        uint256 count;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(core)) fromCore[count++] = logs[i].topics[0];
        }
        assertEq(count, 2, "the core emits the delisting and the sweep");
        assertEq(fromCore[0], IAYCRegistry.AdapterDelisted.selector);
        assertEq(fromCore[1], IAYCRegistry.AdapterSwept.selector);
    }
}
