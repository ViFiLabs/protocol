// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Test} from "@forge-std/Test.sol";
import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {AYC_WRITE_GAS_MAX} from "src/interfaces/IBaseAYCAdapter.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {AycLibHarness} from "test/utils/AycLibHarness.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";

/// @notice The gas a delisting must hold before it asks the venue to sweep: the venue's withdrawal gas cap, with the
/// 1/64 that a call keeps back. The floor is searched for exactly, one unit of gas at a time
contract AycLibSweepGasTest is Test {
    uint256 internal constant CAP = 100e6;
    // The 1/64 a call keeps back, as numerator and denominator of the gas a path must hold per unit it forwards
    uint256 internal constant HOLD_NUM = 64;
    uint256 internal constant HOLD_DEN = 63;

    AdapterAssetMock internal asset;
    AycLibHarness internal metaVifi;
    FaultyAYCAdapter internal first;

    function setUp() public {
        asset = new AdapterAssetMock();
        metaVifi = new AycLibHarness(IERC20(address(asset)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
        first = new FaultyAYCAdapter(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), 200e6);
    }

    /// @dev Lists the venue with a write cap, deploys into it and leaves 30e6 above its ceiling in it, so that a
    /// delisting has something to sweep
    function _stage(uint256 writeGas) internal {
        metaVifi.listAdapter(
            address(first),
            DataTypes.AdmissionParams(CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, writeGas)
        );
        metaVifi.deployIdle(address(first), CAP);
        asset.mint(address(first), 50e6);
        metaVifi.fund(220e6);
        assertEq(asset.balanceOf(address(first)), 30e6, "the venue holds 30e6 above its ceiling");
    }

    function _floorOf(uint256 writeGas) internal pure returns (uint256) {
        return Math.mulDiv(writeGas, HOLD_NUM, HOLD_DEN, Math.Rounding.Ceil);
    }

    function _delistWith(uint256 gas) internal returns (bool ok, bytes memory data) {
        (ok, data) = address(metaVifi).call{gas: gas}(abi.encodeCall(metaVifi.delistAdapter, (address(first))));
    }

    /// @dev The lowest gas, between a `lo` that reverts and a `hi` that delists, at which a delisting goes through
    function _lowestGasThatDelists(uint256 lo, uint256 hi) internal returns (uint256) {
        uint256 snap = vm.snapshotState();
        (bool loOk,) = _delistWith(lo);
        vm.revertToState(snap);
        snap = vm.snapshotState();
        (bool hiOk,) = _delistWith(hi);
        vm.revertToState(snap);
        assertFalse(loOk, "the low bound reverts");
        assertTrue(hiOk, "the high bound delists");
        while (hi - lo > 1) {
            uint256 mid = (lo + hi) / 2;
            snap = vm.snapshotState();
            (bool ok,) = _delistWith(mid);
            vm.revertToState(snap);
            if (ok) hi = mid;
            else lo = mid;
        }
        return hi;
    }

    /// @dev One unit of gas below the floor the delisting reverts with the gas it had and the gas it needed, and
    /// at the floor it asks the venue and sweeps
    function _assertBoundary(uint256 writeGas, uint256 lo, uint256 hi) internal {
        uint256 floor = _floorOf(writeGas);
        uint256 lowest = _lowestGasThatDelists(lo, hi);

        (bool ok, bytes memory data) = _delistWith(lowest - 1);
        assertFalse(ok, "one unit of gas less reverts");
        assertEq(bytes4(data), Errors.AYC__GasBelowFloor.selector, "with the floor error");
        (uint256 available, uint256 required) = abi.decode(_tail(data), (uint256, uint256));
        assertEq(required, floor, "which names the floor");
        assertEq(available, floor - 1, "and that it held one unit of gas less");

        uint256 idleBefore = asset.balanceOf(address(metaVifi));
        (ok,) = _delistWith(lowest);
        assertTrue(ok, "the lowest gas delists");
        assertEq(asset.balanceOf(address(metaVifi)) - idleBefore, 30e6, "and sweeps");
        console.log("write cap / floor / lowest gas that delists:", writeGas, floor, lowest);
        console.log("gas the sweep held at its entry:", first.sweepGasAtEntry());
        assertGe(first.sweepGasAtEntry(), writeGas - SWEEP_ENTRY_SLACK, "the sweep holds about the cap");
    }

    // What the adapter and the call spend between the floor check and the sweep body, with room
    uint256 internal constant SWEEP_ENTRY_SLACK = 20_000;
    // What the test venue's sweep spends beside the gas it burns, its own bookkeeping and the USDC transfer, with room
    uint256 internal constant SWEEP_WORK_GAS = 100_000;

    function _tail(bytes memory data) internal pure returns (bytes memory out) {
        out = new bytes(data.length - 4);
        for (uint256 i = 0; i < out.length; i++) {
            out[i] = data[i + 4];
        }
    }

    function test_delistAdapter_revertsOneUnitBelowTheFloorAndSweepsAtIt() public {
        _stage(TEST_WRITE_GAS);
        assertEq(_floorOf(TEST_WRITE_GAS), 761_905, "750,000 and the 1/64 a call keeps back");
        _assertBoundary(TEST_WRITE_GAS, 700_000, 1_000_000);
    }

    /// @dev The floor follows the venue's own cap, read before the row is deleted: at the compiled maximum it is
    /// 3,047,620
    function test_delistAdapter_theFloorFollowsTheVenuesWriteCap() public {
        _stage(AYC_WRITE_GAS_MAX);
        assertEq(_floorOf(AYC_WRITE_GAS_MAX), 3_047_620);
        _assertBoundary(AYC_WRITE_GAS_MAX, 2_900_000, 3_300_000);
    }

    /// @dev A sweep that needs nearly the whole cap still completes at the floor: the lowest gas that delists is
    /// the same as for a sweep that costs nothing, so the floor and not the sweep sets it
    function test_delistAdapter_aSweepNearTheCapCompletesAtTheFloor() public {
        _stage(TEST_WRITE_GAS);
        uint256 cheapest = _lowestGasThatDelists(700_000, 1_000_000);
        first.setSweepBurn(TEST_WRITE_GAS - SWEEP_WORK_GAS);
        uint256 lowest = _lowestGasThatDelists(700_000, 1_000_000);
        assertEq(lowest, cheapest, "the floor sets the lowest gas");

        uint256 idleBefore = asset.balanceOf(address(metaVifi));
        (bool ok,) = _delistWith(lowest);
        assertTrue(ok);
        assertEq(asset.balanceOf(address(metaVifi)) - idleBefore, 30e6, "and the sweep paid");
    }
}
