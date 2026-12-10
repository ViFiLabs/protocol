// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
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
    AycLibHarness internal metaVifi;
    FaultyAYCAdapter internal first;
    FaultyAYCAdapter internal second;

    function setUp() public {
        asset = new AdapterAssetMock();
        metaVifi = new AycLibHarness(IERC20(address(asset)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
        first = new FaultyAYCAdapter(address(metaVifi), address(asset));
        second = new FaultyAYCAdapter(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), 200e6);
        metaVifi.listAdapter(
            address(first),
            DataTypes.AdmissionParams(CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        metaVifi.deployIdle(address(first), CAP);
    }

    /// @dev Pulls the whole counted value at the ceiling, which leaves 30e6 in the venue
    function _emptyAtTheCeiling() internal {
        asset.mint(address(first), 50e6);
        metaVifi.fund(220e6);
        assertEq(first.principal(), 0);
        assertEq(asset.balanceOf(address(first)), 30e6);
    }

    function test_delistAdapter_emitsTheAmountTheSweepPaid() public {
        _emptyAtTheCeiling();
        vm.expectEmit(true, false, false, true, address(metaVifi));
        emit IAYCRegistry.AdapterSwept(address(first), 30e6);
        metaVifi.delistAdapter(address(first));
    }

    function test_delistAdapter_emitsZeroForAVenueThatHoldsNothing() public {
        metaVifi.fund(200e6);
        assertEq(asset.balanceOf(address(first)), 0);
        vm.expectEmit(true, false, false, true, address(metaVifi));
        emit IAYCRegistry.AdapterSwept(address(first), 0);
        metaVifi.delistAdapter(address(first));
    }

    /// @dev The amount is the core's own balance change, so a venue that pays less than it holds is
    /// reported at what arrived
    function test_delistAdapter_emitsWhatTheCoreReceivedFromAShortVenue() public {
        _emptyAtTheCeiling();
        first.setSweepShortBy(2);
        vm.expectEmit(true, false, false, true, address(metaVifi));
        emit IAYCRegistry.AdapterSwept(address(first), 30e6 - 2);
        metaVifi.delistAdapter(address(first));
    }

    function test_delistAdapter_emitsTheSweepAfterTheDelisting() public {
        _emptyAtTheCeiling();
        vm.recordLogs();
        metaVifi.delistAdapter(address(first));
        Vm.Log[] memory logs = vm.getRecordedLogs();

        bytes32[] memory fromCore = new bytes32[](logs.length);
        uint256 count;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(metaVifi)) fromCore[count++] = logs[i].topics[0];
        }
        assertEq(count, 2, "the core emits the delisting and the sweep");
        assertEq(fromCore[0], IAYCRegistry.AdapterDelisted.selector);
        assertEq(fromCore[1], IAYCRegistry.AdapterSwept.selector);
    }

    /*  a sweep that fails  */

    // Spelled out, so that the cases below name the exact bytes the library must use
    bytes32 internal constant SWEEP_FAILED_TOPIC = keccak256("AdapterSweepFailed(address,bytes4)");
    bytes4 internal constant SWEEP_FAILED_SILENTLY = bytes4(keccak256("AYC__SweepFailedSilently(address)"));

    /// @dev The core's events of one delisting, in order, and the reason the one failed sweep carried
    function _delistAndRead(address venue) internal returns (bytes32[] memory topics, bytes4 reason) {
        vm.recordLogs();
        metaVifi.delistAdapter(venue);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        topics = new bytes32[](logs.length);
        uint256 count;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(metaVifi)) continue;
            topics[count++] = logs[i].topics[0];
            if (logs[i].topics[0] == SWEEP_FAILED_TOPIC) {
                assertEq(address(uint160(uint256(logs[i].topics[1]))), venue, "the event names the venue");
                reason = abi.decode(logs[i].data, (bytes4));
            }
        }
        assembly ("memory-safe") {
            mstore(topics, count)
        }
    }

    function test_delistAdapter_aSweepThatRevertsWithAStringDelistsAndEmitsTheReason() public {
        _emptyAtTheCeiling();
        first.setSweepFails(true);

        (bytes32[] memory topics, bytes4 reason) = _delistAndRead(address(first));

        assertEq(topics.length, 2, "the delisting and the failed sweep");
        assertEq(topics[0], IAYCRegistry.AdapterDelisted.selector);
        assertEq(topics[1], SWEEP_FAILED_TOPIC, "and no payment is reported");
        assertEq(reason, bytes4(keccak256("Error(string)")), "the reason is the selector of the revert");
        assertEq(metaVifi.adapterCount(), 0, "the venue is gone");
        assertEq(asset.balanceOf(address(first)), 30e6, "what it held stays in it");
        assertEq(asset.balanceOf(address(metaVifi)), 220e6, "and the core received nothing");
    }

    function test_delistAdapter_aSweepThatRevertsWithACustomErrorCarriesItsSelector() public {
        _emptyAtTheCeiling();
        first.setSweepRevertData(abi.encodeWithSelector(bytes4(0xdeadbeef), uint256(7)));

        (, bytes4 reason) = _delistAndRead(address(first));

        assertEq(reason, bytes4(0xdeadbeef));
        assertEq(metaVifi.adapterCount(), 0);
    }

    /// @dev Revert data shorter than a selector is still data: the reason is the bytes it has, padded with zeros
    function test_delistAdapter_aSweepThatRevertsWithTwoBytesIsCaughtAndPadded() public {
        _emptyAtTheCeiling();
        first.setSweepRevertData(hex"abcd");

        (, bytes4 reason) = _delistAndRead(address(first));

        assertEq(reason, bytes4(0xabcd0000));
        assertEq(metaVifi.adapterCount(), 0);
    }

    /// @dev No revert data is what an out-of-gas call and a bare revert both return, so it says nothing about the
    /// venue. The whole delisting reverts and the venue is listed as it was
    function test_delistAdapter_aSweepThatRevertsWithNoDataRevertsTheDelisting() public {
        _emptyAtTheCeiling();
        first.setSweepRevertData("");

        vm.expectRevert(abi.encodeWithSelector(SWEEP_FAILED_SILENTLY, address(first)));
        metaVifi.delistAdapter(address(first));

        assertEq(metaVifi.adapterCount(), 1, "the venue is still listed");
        assertEq(metaVifi.admissionParams(address(first)).exposureCap, CAP, "with its row");
        assertEq(asset.balanceOf(address(first)), 30e6);
    }

    /// @dev A sweep that burns all the gas it is given fails with no data, so it reverts the delisting too
    function test_delistAdapter_aSweepThatRunsOutOfGasRevertsTheDelisting() public {
        _emptyAtTheCeiling();
        first.setSweepBurn(type(uint64).max);

        vm.expectRevert(abi.encodeWithSelector(SWEEP_FAILED_SILENTLY, address(first)));
        metaVifi.delistAdapter{gas: 2_000_000}(address(first));

        assertEq(metaVifi.adapterCount(), 1, "the venue is still listed");
    }

    /// @dev The registry is cleaned before the sweep is asked, so a caught failure leaves the same registry as a
    /// sweep that paid: the other venue keeps its place, and the removed one carries no row, watermark or flag
    function test_delistAdapter_aCaughtFailureLeavesTheRegistryAsAPaidSweepDoes() public {
        metaVifi.listAdapter(
            address(second),
            DataTypes.AdmissionParams(CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        _emptyAtTheCeiling();
        first.setSweepFails(true);

        metaVifi.delistAdapter(address(first));

        assertEq(metaVifi.adapterCount(), 1);
        assertEq(metaVifi.adapters(0), address(second), "the other venue moved up");
        assertEq(metaVifi.admissionParams(address(first)).exposureCap, 0, "the row is gone");
        assertEq(metaVifi.aycMarked(address(first)), 0, "and the watermark");
    }

    /// @dev A venue that failed to sweep is listed again and delisted again once it can pay. The first delisting
    /// left the value in it, and the second moves it to the core
    function test_delistAdapter_aRelistingAndASecondDelistingSweepWhatAFailedSweepLeft() public {
        _emptyAtTheCeiling();
        first.setSweepFails(true);
        metaVifi.delistAdapter(address(first));
        first.setSweepFails(false);

        metaVifi.listAdapter(
            address(first),
            DataTypes.AdmissionParams(0, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        (bytes32[] memory topics,) = _delistAndRead(address(first));

        assertEq(topics[1], IAYCRegistry.AdapterSwept.selector);
        assertEq(asset.balanceOf(address(first)), 0, "the venue holds nothing");
        assertEq(asset.balanceOf(address(metaVifi)), 250e6, "and the core holds what it held");
    }
}
