// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {
    AYC_READ_GAS_MAX,
    AYC_READ_GAS_MIN,
    AYC_WRITE_GAS_MAX,
    AYC_WRITE_GAS_MIN,
    IBaseAYCAdapter
} from "src/interfaces/IBaseAYCAdapter.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {AycLibHarness} from "test/utils/AycLibHarness.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";

/// @notice Each venue has its own read and withdrawal gas caps, set at listing inside a compiled range and raised
/// only by the Curator, and the venue set must fit one transaction. The model of the budgets is restated here from
/// the call counts of each path, not read from the library.
contract AycLibGasCapsTest is Test {
    uint256 internal constant TX_GAS = 16_777_216; // 2^24, the per-transaction gas cap
    uint256 internal constant OVERHEAD = 2_000_000;
    uint256 internal constant RELAY_FRAMES = 3;
    uint256 internal constant HELD = 100e6;
    uint256 internal constant PAY = 50e6;
    // The most default-cap venues the bound admits, restated from the model below
    uint256 internal constant DEFAULT_VENUES = 5;

    bytes4 internal constant VALUATION = IBaseAYCAdapter.valuationInUSDC.selector;
    bytes4 internal constant PRICE = IBaseAYCAdapter.priceUpdatedAt.selector;
    bytes4 internal constant LIQUIDITY = IBaseAYCAdapter.withdrawableNow.selector;
    bytes4 internal constant PRINCIPAL = IBaseAYCAdapter.principal.selector;
    bytes4 internal constant WITHDRAW = IBaseAYCAdapter.withdrawExact.selector;

    // A cap above the default and a read that costs between the two
    uint256 internal constant RAISED_READ = 600_000;
    uint256 internal constant HEAVY_READ = 400_000;
    uint256 internal constant RAISED_WRITE = 1_200_000;
    uint256 internal constant HEAVY_WRITE = 800_000;

    AdapterAssetMock internal asset;
    AycLibHarness internal core;
    GasScriptedVenue[] internal venues;
    uint256[] internal reads;
    uint256[] internal writes;

    function setUp() public {
        asset = new AdapterAssetMock();
        core = new AycLibHarness(IERC20(address(asset)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _params(uint256 cap, uint256 readGas, uint256 writeGas)
        internal
        pure
        returns (DataTypes.AdmissionParams memory)
    {
        return DataTypes.AdmissionParams(cap, 2_000, 21 days, 7 days, readGas, writeGas);
    }

    /// @dev Lists a venue with the given caps and, when held is nonzero, deploys that much into it
    function _venue(uint256 held, uint256 readGas, uint256 writeGas) internal returns (GasScriptedVenue v) {
        v = new GasScriptedVenue(address(core), address(asset));
        asset.mint(address(core), held);
        core.listAdapter(address(v), _params(held, readGas, writeGas));
        venues.push(v);
        reads.push(readGas);
        writes.push(writeGas);
        if (held != 0) core.deployIdle(address(v), held);
    }

    function _call(address target, bytes memory data, uint256 gasLimit) internal returns (bool ok, bytes memory ret) {
        (ok, ret) = target.call{gas: gasLimit}(data);
    }

    function _silentInStatus(GasScriptedVenue v) internal view returns (bool) {
        (, address[] memory unreadable) = core.aycStatus();
        for (uint256 i = 0; i < unreadable.length; i++) {
            if (unreadable[i] == address(v)) return true;
        }
        return false;
    }

    function _floorArgs(bytes memory ret) internal pure returns (uint256 available, uint256 required) {
        require(ret.length >= 68 && bytes4(ret) == Errors.AYC__GasBelowFloor.selector, "not a floor revert");
        assembly ("memory-safe") {
            available := mload(add(ret, 0x24))
            required := mload(add(ret, 0x44))
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The model, from call counts              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _ceil64(uint256 x) internal pure returns (uint256) {
        return (x * 64 + 62) / 63;
    }

    /// @dev A mark costs a venue four reads, the write-down three
    function _sumReads(uint256[] memory r, uint256 perVenue) internal pure returns (uint256 sum) {
        for (uint256 i = 0; i < r.length; i++) {
            sum += perVenue * r[i];
        }
    }

    /// @dev A payout costs a venue two reads and two writes, and one retry of two reads and a write is added for
    /// the venue where it costs most, when there are two venues or more
    function _fundBudget(uint256[] memory r, uint256[] memory w) internal pure returns (uint256 sum) {
        uint256 retry;
        for (uint256 i = 0; i < r.length; i++) {
            sum += 2 * r[i] + 2 * w[i];
            uint256 oneRetry = 2 * r[i] + w[i];
            if (oneRetry > retry) retry = oneRetry;
        }
        if (r.length > 1) sum += retry;
    }

    /// @dev What the bound requires of the largest budget: the 64/63 reserve, the overhead, then one reserve per
    /// relay frame
    function _needed(uint256 worstBudget) internal pure returns (uint256 needed) {
        needed = _ceil64(worstBudget) + OVERHEAD;
        for (uint256 k = 0; k < RELAY_FRAMES; k++) {
            needed = _ceil64(needed);
        }
    }

    function _worst(uint256[] memory r, uint256[] memory w) internal pure returns (uint256) {
        uint256 a = _sumReads(r, 4);
        uint256 b = _sumReads(r, 3);
        uint256 c = _fundBudget(r, w);
        return a > b ? (a > c ? a : c) : (b > c ? b : c);
    }

    function _defaults(uint256 n) internal pure returns (uint256[] memory r, uint256[] memory w) {
        r = new uint256[](n);
        w = new uint256[](n);
        for (uint256 i = 0; i < n; i++) {
            r[i] = AYC_READ_GAS_MIN;
            w[i] = AYC_WRITE_GAS_MIN;
        }
    }

    function test_model_fiveDefaultVenuesFitAndSixDoNot() public pure {
        (uint256[] memory r5, uint256[] memory w5) = _defaults(5);
        (uint256[] memory r6, uint256[] memory w6) = _defaults(6);
        assertEq(_needed(_worst(r5, w5)), 14_717_244, "five venues: 11,850,000 of caps");
        assertLe(_needed(_worst(r5, w5)), TX_GAS);
        assertGt(_needed(_worst(r6, w6)), TX_GAS, "six venues: 13,950,000 of caps");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Listing: the range                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_constants_theRangeIsFourTimesTheFloor() public pure {
        assertEq(AYC_READ_GAS_MIN, 300_000);
        assertEq(AYC_WRITE_GAS_MIN, 750_000);
        assertEq(AYC_READ_GAS_MAX, 1_200_000);
        assertEq(AYC_WRITE_GAS_MAX, 3_000_000);
    }

    function _list(uint256 readGas, uint256 writeGas) internal {
        GasScriptedVenue v = new GasScriptedVenue(address(core), address(asset));
        core.listAdapter(address(v), _params(0, readGas, writeGas));
    }

    /// @dev Lists a fresh venue and expects the exact revert, with the venue built before the expectation
    function _listRevert(uint256 readGas, uint256 writeGas, bytes memory expected) internal {
        GasScriptedVenue v = new GasScriptedVenue(address(core), address(asset));
        vm.expectRevert(expected);
        core.listAdapter(address(v), _params(0, readGas, writeGas));
    }

    function _readRange(uint256 gas) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(Errors.AYC__ReadGasOutOfRange.selector, gas);
    }

    function _writeRange(uint256 gas) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(Errors.AYC__WriteGasOutOfRange.selector, gas);
    }

    function test_listAdapter_readGasRange() public {
        _listRevert(AYC_READ_GAS_MIN - 1, AYC_WRITE_GAS_MIN, _readRange(AYC_READ_GAS_MIN - 1));
        _list(AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        _list(AYC_READ_GAS_MAX, AYC_WRITE_GAS_MIN);
        _listRevert(AYC_READ_GAS_MAX + 1, AYC_WRITE_GAS_MIN, _readRange(AYC_READ_GAS_MAX + 1));
        _listRevert(0, AYC_WRITE_GAS_MIN, _readRange(0));
        assertEq(core.adapterCount(), 2);
    }

    function test_listAdapter_writeGasRange() public {
        _listRevert(AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN - 1, _writeRange(AYC_WRITE_GAS_MIN - 1));
        _list(AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        _list(AYC_READ_GAS_MIN, AYC_WRITE_GAS_MAX);
        _listRevert(AYC_READ_GAS_MIN, AYC_WRITE_GAS_MAX + 1, _writeRange(AYC_WRITE_GAS_MAX + 1));
        _listRevert(AYC_READ_GAS_MIN, 0, _writeRange(0));
        assertEq(core.adapterCount(), 2);
    }

    function test_listAdapter_storesTheCaps() public {
        GasScriptedVenue v = _venue(0, 450_000, 900_000);
        DataTypes.AdmissionParams memory stored = core.admissionParams(address(v));
        assertEq(stored.readGas, 450_000);
        assertEq(stored.writeGas, 900_000);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The raise: raise only                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_raise_raisesBothCapsAndEmitsTheOldAndNewValues() public {
        GasScriptedVenue v = _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        vm.expectEmit(true, false, false, true, address(core));
        emit IAYCRegistry.AdapterGasCapsRaised(address(v), AYC_READ_GAS_MIN, 450_000, AYC_WRITE_GAS_MIN, 900_000);
        core.raiseAdapterGasCaps(address(v), 450_000, 900_000);
        DataTypes.AdmissionParams memory stored = core.admissionParams(address(v));
        assertEq(stored.readGas, 450_000);
        assertEq(stored.writeGas, 900_000);
        assertEq(stored.exposureCap, 0, "the rest of the row is untouched");
        assertEq(stored.maxAge, 21 days);
    }

    function test_raise_anEqualValueLeavesThatCapAsItIs() public {
        GasScriptedVenue v = _venue(0, 450_000, 900_000);
        core.raiseAdapterGasCaps(address(v), 450_000, 1_000_000);
        assertEq(core.admissionParams(address(v)).readGas, 450_000, "read stays");
        assertEq(core.admissionParams(address(v)).writeGas, 1_000_000, "write raised alone");
        core.raiseAdapterGasCaps(address(v), 500_000, 1_000_000);
        assertEq(core.admissionParams(address(v)).readGas, 500_000, "read raised alone");
        // Both equal changes nothing, which reverts
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NothingToStep.selector, address(v)));
        core.raiseAdapterGasCaps(address(v), 500_000, 1_000_000);
    }

    function test_raise_aLowerValueRevertsForEitherCap() public {
        GasScriptedVenue v = _venue(0, 450_000, 900_000);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.AYC__GasCapLowered.selector, address(v), 450_000, 900_000, 449_999, 900_000)
        );
        core.raiseAdapterGasCaps(address(v), 449_999, 900_000);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.AYC__GasCapLowered.selector, address(v), 450_000, 900_000, 450_000, 899_999)
        );
        core.raiseAdapterGasCaps(address(v), 450_000, 899_999);
        // One cap up does not excuse the other falling
        vm.expectRevert(
            abi.encodeWithSelector(Errors.AYC__GasCapLowered.selector, address(v), 450_000, 900_000, 500_000, 800_000)
        );
        core.raiseAdapterGasCaps(address(v), 500_000, 800_000);
    }

    /// @dev One below the floor is below the venue's own cap, so it reads as lowered
    function test_raise_oneBelowTheFloorIsALowering() public {
        GasScriptedVenue v = _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.AYC__GasCapLowered.selector,
                address(v),
                AYC_READ_GAS_MIN,
                AYC_WRITE_GAS_MIN,
                AYC_READ_GAS_MIN - 1,
                AYC_WRITE_GAS_MIN
            )
        );
        core.raiseAdapterGasCaps(address(v), AYC_READ_GAS_MIN - 1, AYC_WRITE_GAS_MIN);
    }

    function test_raise_theHardMaximumIsTheLimit() public {
        GasScriptedVenue v = _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__ReadGasOutOfRange.selector, AYC_READ_GAS_MAX + 1));
        core.raiseAdapterGasCaps(address(v), AYC_READ_GAS_MAX + 1, AYC_WRITE_GAS_MIN);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__WriteGasOutOfRange.selector, AYC_WRITE_GAS_MAX + 1));
        core.raiseAdapterGasCaps(address(v), AYC_READ_GAS_MIN, AYC_WRITE_GAS_MAX + 1);
        core.raiseAdapterGasCaps(address(v), AYC_READ_GAS_MAX, AYC_WRITE_GAS_MAX);
        assertEq(core.admissionParams(address(v)).readGas, AYC_READ_GAS_MAX);
        assertEq(core.admissionParams(address(v)).writeGas, AYC_WRITE_GAS_MAX);
    }

    function test_raise_anUnlistedVenueReverts() public {
        GasScriptedVenue stranger = new GasScriptedVenue(address(core), address(asset));
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NotListed.selector, address(stranger)));
        core.raiseAdapterGasCaps(address(stranger), 450_000, 900_000);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  The bound on the venue set                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_bound_fiveDefaultVenuesAreListedAndTheSixthIsRefused() public {
        for (uint256 i = 0; i < DEFAULT_VENUES; i++) {
            _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        }
        assertEq(core.adapterCount(), DEFAULT_VENUES);
        (uint256[] memory r6, uint256[] memory w6) = _defaults(DEFAULT_VENUES + 1);
        GasScriptedVenue sixth = new GasScriptedVenue(address(core), address(asset));
        DataTypes.AdmissionParams memory params = _params(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__GasBudgetTooLarge.selector, _needed(_worst(r6, w6)), TX_GAS));
        core.listAdapter(address(sixth), params);
        // A delisting frees room
        core.delistAdapter(address(venues[0]));
        core.listAdapter(address(sixth), params);
        assertEq(core.adapterCount(), DEFAULT_VENUES);
    }

    /// @dev A bigger venue takes more of the budget: one venue at the maximum caps leaves room for fewer others
    function test_bound_aHeavyVenueLeavesRoomForFewerOthers() public {
        _venue(0, AYC_READ_GAS_MAX, AYC_WRITE_GAS_MAX);
        uint256 listed = 1;
        while (true) {
            reads.push(AYC_READ_GAS_MIN);
            writes.push(AYC_WRITE_GAS_MIN);
            bool fits = _needed(_worst(reads, writes)) <= TX_GAS;
            if (!fits) {
                reads.pop();
                writes.pop();
                break;
            }
            listed++;
        }
        // The model says how many default venues fit beside the heavy one. The library agrees, to the venue.
        for (uint256 i = 1; i < listed; i++) {
            GasScriptedVenue v = new GasScriptedVenue(address(core), address(asset));
            core.listAdapter(address(v), _params(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN));
        }
        assertEq(core.adapterCount(), listed);
        assertLt(listed, DEFAULT_VENUES, "fewer than five venues fit beside one at the maximum");
        GasScriptedVenue extra = new GasScriptedVenue(address(core), address(asset));
        vm.expectRevert();
        core.listAdapter(address(extra), _params(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN));
    }

    /// @dev The largest read cap one raise may reach with four other default venues, found by the model, is
    /// accepted, and one gas more is refused with the model's figure
    function test_bound_aRaiseIsAcceptedAtTheLargestFittingReadCapAndRefusedAboveIt() public {
        for (uint256 i = 0; i < DEFAULT_VENUES; i++) {
            _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        }
        uint256 best = AYC_READ_GAS_MIN;
        for (uint256 g = AYC_READ_GAS_MIN; g <= AYC_READ_GAS_MAX; g += 1_000) {
            reads[0] = g;
            if (_needed(_worst(reads, writes)) > TX_GAS) break;
            best = g;
        }
        // The coarse walk finds the edge to within a thousand; walk the last stretch exactly
        for (uint256 g = best; g <= AYC_READ_GAS_MAX; g++) {
            reads[0] = g;
            if (_needed(_worst(reads, writes)) > TX_GAS) break;
            best = g;
        }
        assertLt(best, AYC_READ_GAS_MAX, "the edge lies inside the range");
        core.raiseAdapterGasCaps(address(venues[0]), best, AYC_WRITE_GAS_MIN);
        reads[0] = best + 1;
        vm.expectRevert(
            abi.encodeWithSelector(Errors.AYC__GasBudgetTooLarge.selector, _needed(_worst(reads, writes)), TX_GAS)
        );
        core.raiseAdapterGasCaps(address(venues[0]), best + 1, AYC_WRITE_GAS_MIN);
        assertEq(core.admissionParams(address(venues[0])).readGas, best, "the refused raise changed nothing");
    }

    function test_bound_aRaiseIsAcceptedAtTheLargestFittingWriteCapAndRefusedAboveIt() public {
        for (uint256 i = 0; i < DEFAULT_VENUES; i++) {
            _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        }
        uint256 best = AYC_WRITE_GAS_MIN;
        for (uint256 g = AYC_WRITE_GAS_MIN; g <= AYC_WRITE_GAS_MAX; g += 1_000) {
            writes[0] = g;
            if (_needed(_worst(reads, writes)) > TX_GAS) break;
            best = g;
        }
        for (uint256 g = best; g <= AYC_WRITE_GAS_MAX; g++) {
            writes[0] = g;
            if (_needed(_worst(reads, writes)) > TX_GAS) break;
            best = g;
        }
        assertLt(best, AYC_WRITE_GAS_MAX, "the edge lies inside the range");
        core.raiseAdapterGasCaps(address(venues[0]), AYC_READ_GAS_MIN, best);
        writes[0] = best + 1;
        vm.expectRevert(
            abi.encodeWithSelector(Errors.AYC__GasBudgetTooLarge.selector, _needed(_worst(reads, writes)), TX_GAS)
        );
        core.raiseAdapterGasCaps(address(venues[0]), AYC_READ_GAS_MIN, best + 1);
    }

    /// @dev With a single venue every cap pair in the range fits: the range is sized so one venue always can
    function test_bound_oneVenueFitsAtTheMaximumCaps() public {
        _venue(0, AYC_READ_GAS_MAX, AYC_WRITE_GAS_MAX);
        assertEq(core.adapterCount(), 1);
        assertLe(_needed(_worst(reads, writes)), TX_GAS);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                The floors follow the venue caps            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Reads the floor each path reports at a gas limit far below it, for the listed venue set
    function _reportedFloors() internal returns (uint256 fundFloor, uint256 markFloor, uint256 raiseFloor) {
        (bool ok, bytes memory ret) = _call(address(core), abi.encodeCall(core.fund, (PAY)), 700_000);
        assertFalse(ok);
        (, fundFloor) = _floorArgs(ret);
        (ok, ret) = _call(address(core), abi.encodeCall(core.markYield, ()), 700_000);
        assertFalse(ok);
        (, markFloor) = _floorArgs(ret);
        (ok, ret) = _call(address(core), abi.encodeCall(core.lowerWatermarksForRaise, (1)), 700_000);
        assertFalse(ok);
        (, raiseFloor) = _floorArgs(ret);
    }

    function _assertFloorsEqualTheModel() internal {
        (uint256 fundFloor, uint256 markFloor, uint256 raiseFloor) = _reportedFloors();
        assertEq(fundFloor, _ceil64(_fundBudget(reads, writes)), "fund floor");
        assertEq(markFloor, _ceil64(_sumReads(reads, 4)), "mark floor");
        assertEq(raiseFloor, _ceil64(_sumReads(reads, 3)), "write-down floor");
    }

    function test_floors_followTheCapsOfEachVenue() public {
        _venue(0, 450_000, 900_000);
        _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        _venue(0, 700_000, 1_500_000);
        _assertFloorsEqualTheModel();
    }

    /// @dev A raise moves every floor, and the floors never use the compiled defaults
    function test_floors_moveWithARaise() public {
        _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        (uint256 beforeFund,,) = _reportedFloors();
        core.raiseAdapterGasCaps(address(venues[1]), 500_000, 1_100_000);
        reads[1] = 500_000;
        writes[1] = 1_100_000;
        (uint256 afterFund,,) = _reportedFloors();
        assertGt(afterFund, beforeFund);
        _assertFloorsEqualTheModel();
    }

    /// @dev For any venue count and any caps in the range, every floor equals the model's sum. A venue the bound
    /// refuses is left out, so the set the library holds is the set the model sees
    function test_fuzz_everyFloorEqualsTheModelSum(uint256 seed, uint8 count) public {
        uint256 n = bound(count, 1, 5);
        for (uint256 i = 0; i < n; i++) {
            uint256 r = bound(uint256(keccak256(abi.encode(seed, i, "r"))), AYC_READ_GAS_MIN, AYC_READ_GAS_MAX);
            uint256 w = bound(uint256(keccak256(abi.encode(seed, i, "w"))), AYC_WRITE_GAS_MIN, AYC_WRITE_GAS_MAX);
            GasScriptedVenue v = new GasScriptedVenue(address(core), address(asset));
            reads.push(r);
            writes.push(w);
            if (_needed(_worst(reads, writes)) > TX_GAS) {
                vm.expectRevert(
                    abi.encodeWithSelector(
                        Errors.AYC__GasBudgetTooLarge.selector, _needed(_worst(reads, writes)), TX_GAS
                    )
                );
                core.listAdapter(address(v), _params(0, r, w));
                reads.pop();
                writes.pop();
            } else {
                core.listAdapter(address(v), _params(0, r, w));
                venues.push(v);
            }
        }
        if (core.adapterCount() == 0) return;
        _assertFloorsEqualTheModel();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*          A venue that outgrows its cap, and the remedy     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A venue whose valuation costs more than its read cap reads as silent, so a payout cannot use it.
    /// After the Curator raises the cap it answers again and pays
    function test_heavierVenue_goesSilentThenPaysAfterTheReadCapIsRaised() public {
        GasScriptedVenue v = _venue(HELD, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        v.script(VALUATION, GasScriptedVenue.Mode.Spend, AYC_READ_GAS_MIN + 20_000);
        assertTrue(_silentInStatus(v), "the heavier venue is silent");
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.VenueCannotPay.selector, 0, PAY, hex""));
        core.fund(PAY);

        core.raiseAdapterGasCaps(address(v), 450_000, AYC_WRITE_GAS_MIN);
        assertFalse(_silentInStatus(v), "it answers after the raise");
        core.fund(PAY);
        assertEq(asset.balanceOf(address(core)), PAY, "and pays");
    }

    function test_heavierWithdrawal_refusesThenPaysAfterTheWriteCapIsRaised() public {
        GasScriptedVenue v = _venue(HELD, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        v.script(WITHDRAW, GasScriptedVenue.Mode.Spend, AYC_WRITE_GAS_MIN + 20_000);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.VenueCannotPay.selector, 0, PAY, hex""));
        core.fund(PAY);

        core.raiseAdapterGasCaps(address(v), AYC_READ_GAS_MIN, 1_000_000);
        core.fund(PAY);
        assertEq(asset.balanceOf(address(core)), PAY);
    }

    /// @dev An empty venue that outgrew its cap cannot be delisted, because delisting needs it to answer. The
    /// raise makes it answer, and the delisting works again
    function test_delistAdapter_worksAgainAfterTheCapIsRaised() public {
        GasScriptedVenue v = _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        v.script(VALUATION, GasScriptedVenue.Mode.Spend, AYC_READ_GAS_MIN + 20_000);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__UnreadableVenue.selector, address(v)));
        core.delistAdapter(address(v));
        assertEq(core.adapterCount(), 1);

        core.raiseAdapterGasCaps(address(v), 450_000, AYC_WRITE_GAS_MIN);
        core.delistAdapter(address(v));
        assertEq(core.adapterCount(), 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*      Every call site uses the venue's own cap              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Each test lists a venue with a raised cap and scripts the call to cost between the default cap and the
    /// raised one, so it works only if the call site passes that venue's own cap

    function test_site_valuationReadInTheStatus() public {
        GasScriptedVenue v = _venue(HELD, RAISED_READ, AYC_WRITE_GAS_MIN);
        v.script(VALUATION, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        assertFalse(_silentInStatus(v));
    }

    function test_site_priceTimeRead() public {
        GasScriptedVenue v = _venue(HELD, RAISED_READ, AYC_WRITE_GAS_MIN);
        v.script(PRICE, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        assertFalse(_silentInStatus(v));
    }

    function test_site_principalReadOfAnUntrustedVenue() public {
        GasScriptedVenue v = _venue(0, RAISED_READ, AYC_WRITE_GAS_MIN);
        v.script(PRICE, GasScriptedVenue.Mode.Revert, 0);
        v.script(PRINCIPAL, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        assertFalse(_silentInStatus(v), "the empty venue counts: its principal answered");
    }

    function test_site_valuationReadInFund() public {
        GasScriptedVenue v = _venue(HELD, RAISED_READ, AYC_WRITE_GAS_MIN);
        v.script(VALUATION, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        core.fund(PAY);
        assertEq(asset.balanceOf(address(core)), PAY);
    }

    function test_site_liquidityRead() public {
        GasScriptedVenue first = _venue(HELD, RAISED_READ, AYC_WRITE_GAS_MIN);
        _venue(HELD, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        first.setLiquidityCap(40e6);
        first.script(LIQUIDITY, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        vm.expectCall(address(first), abi.encodeCall(first.withdrawExact, (40e6, address(core))), 1);
        core.fund(60e6);
    }

    function test_site_withdrawal() public {
        GasScriptedVenue v = _venue(HELD, AYC_READ_GAS_MIN, RAISED_WRITE);
        v.script(WITHDRAW, GasScriptedVenue.Mode.Spend, HEAVY_WRITE);
        core.fund(PAY);
        assertEq(asset.balanceOf(address(core)), PAY);
    }

    /// @dev The full-pull fallback is a second withdrawal under the same venue cap
    function test_site_fullPullFallback() public {
        GasScriptedVenue v = _venue(HELD, AYC_READ_GAS_MIN, RAISED_WRITE);
        uint256 entry = _entryGasOfWithdraw(v, RAISED_WRITE);
        v.script(WITHDRAW, GasScriptedVenue.Mode.FrictionOnPart, entry);
        core.fund(PAY);
        assertEq(asset.balanceOf(address(core)), HELD, "the fallback pulled the whole position");
        // One unit more than the venue's own cap refuses the fallback
        asset.burn(address(core), HELD);
        asset.mint(address(v), HELD);
        v.script(WITHDRAW, GasScriptedVenue.Mode.FrictionOnPart, entry + 1);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.VenueCannotPay.selector, 0, PAY, hex"08c379a0"));
        core.fund(PAY);
    }

    /// @dev What a venue entering a withdrawal with exactly its write cap sees as its entry gas
    function _entryGasOfWithdraw(GasScriptedVenue v, uint256 cap) internal returns (uint256) {
        v.script(WITHDRAW, GasScriptedVenue.Mode.ReportGas, 0);
        uint256 g = this.entryProbe(v, cap);
        v.script(WITHDRAW, GasScriptedVenue.Mode.Honest, 0);
        return g;
    }

    function entryProbe(GasScriptedVenue v, uint256 cap) external returns (uint256) {
        return v.withdrawExact{gas: cap}(0, address(this));
    }

    function test_site_principalReadInDeployIdle() public {
        GasScriptedVenue w = new GasScriptedVenue(address(core), address(asset));
        asset.mint(address(core), HELD);
        core.listAdapter(address(w), _params(HELD, RAISED_READ, AYC_WRITE_GAS_MIN));
        w.script(PRINCIPAL, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        core.deployIdle(address(w), HELD);
        assertEq(core.aycMarked(address(w)), HELD, "the deposit went through");
    }

    function test_site_valuationReadsOfDeployIdle() public {
        GasScriptedVenue w = new GasScriptedVenue(address(core), address(asset));
        asset.mint(address(core), HELD);
        core.listAdapter(address(w), _params(HELD, RAISED_READ, AYC_WRITE_GAS_MIN));
        // The read before the deposit and the read after it both cost more than the default cap
        w.script(VALUATION, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        core.deployIdle(address(w), HELD);
        assertEq(core.aycMarked(address(w)), HELD);
    }

    function test_site_postDepositValuationRead() public {
        GasScriptedVenue w = new GasScriptedVenue(address(core), address(asset));
        asset.mint(address(core), HELD);
        core.listAdapter(address(w), _params(HELD, RAISED_READ, AYC_WRITE_GAS_MIN));
        // Only the read after the deposit is heavy: the venue turns heavy when it takes the deposit
        w.script(IBaseAYCAdapter.deposit.selector, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        core.deployIdle(address(w), HELD);
        assertEq(core.aycMarked(address(w)), HELD);
    }

    function test_site_principalReadInDelistAdapter() public {
        GasScriptedVenue v = _venue(0, RAISED_READ, AYC_WRITE_GAS_MIN);
        v.script(PRINCIPAL, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        core.delistAdapter(address(v));
        assertEq(core.adapterCount(), 0);
    }

    function test_site_valuationReadInDelistAdapter() public {
        GasScriptedVenue v = _venue(0, RAISED_READ, AYC_WRITE_GAS_MIN);
        v.script(VALUATION, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        core.delistAdapter(address(v));
        assertEq(core.adapterCount(), 0);
    }

    /// @dev The four listing views run under the cap the listing itself names
    function test_site_listingViews() public {
        GasScriptedVenue v = new GasScriptedVenue(address(core), address(asset));
        v.script(IBaseAYCAdapter.metaVifi.selector, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        core.listAdapter(address(v), _params(0, RAISED_READ, AYC_WRITE_GAS_MIN));
        GasScriptedVenue u = new GasScriptedVenue(address(core), address(asset));
        u.script(IBaseAYCAdapter.usdc.selector, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        core.listAdapter(address(u), _params(0, RAISED_READ, AYC_WRITE_GAS_MIN));
        GasScriptedVenue t = new GasScriptedVenue(address(core), address(asset));
        t.script(IBaseAYCAdapter.isSynchronous.selector, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        core.listAdapter(address(t), _params(0, RAISED_READ, AYC_WRITE_GAS_MIN));
        GasScriptedVenue s = new GasScriptedVenue(address(core), address(asset));
        s.script(IBaseAYCAdapter.valuationRoundingBound.selector, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        core.listAdapter(address(s), _params(0, RAISED_READ, AYC_WRITE_GAS_MIN));
        assertEq(core.adapterCount(), 4);
    }

    /// @dev The mark's principal read, for an empty venue whose watermark is above its value, runs under the
    /// venue's own cap: when it answers, the empty venue's watermark is cleared
    function test_site_principalReadInTheMark() public {
        GasScriptedVenue v = _venue(0, RAISED_READ, AYC_WRITE_GAS_MIN);
        core.setMarked(address(v), HELD);
        v.script(PRINCIPAL, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        core.markYield();
        assertEq(core.aycMarked(address(v)), 0, "the principal read answered, so the empty venue was cleared");
    }
}
