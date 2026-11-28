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
    uint256 internal constant OVERHEAD = 1_000_000;
    uint256 internal constant RELAY_FRAMES = 3;
    uint256 internal constant HELD = 100e6;
    uint256 internal constant PAY = 50e6;
    // The most venues the registry holds
    uint256 internal constant MAX_VENUES = 10;
    // The factor a listing leaves room to raise each venue's caps by, one venue at a time
    uint256 internal constant ROOM_FACTOR = 2;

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

    /// @dev What the bound requires of the largest budget: the 64/63 reserve, the overhead, then one reserve per
    /// relay frame
    function _needed(uint256 worstBudget) internal pure returns (uint256 needed) {
        needed = _ceil64(worstBudget) + OVERHEAD;
        for (uint256 k = 0; k < RELAY_FRAMES; k++) {
            needed = _ceil64(needed);
        }
    }

    /// @dev The largest budget over the venue set that a path reads every venue for: the mark, whose four reads a
    /// venue exceed the write-down's three. A payout asks one venue at a time and is not in the bound
    function _worst(uint256[] memory r, uint256[] memory) internal pure returns (uint256) {
        return _sumReads(r, 4);
    }

    function _defaults(uint256 n) internal pure returns (uint256[] memory r, uint256[] memory w) {
        r = new uint256[](n);
        w = new uint256[](n);
        for (uint256 i = 0; i < n; i++) {
            r[i] = AYC_READ_GAS_MIN;
            w[i] = AYC_WRITE_GAS_MIN;
        }
    }

    /// @dev The caps with the venue at index k doubled, each cap held at its compiled maximum
    function _doubledAt(uint256[] memory r, uint256[] memory w, uint256 k)
        internal
        pure
        returns (uint256[] memory dr, uint256[] memory dw)
    {
        dr = new uint256[](r.length);
        dw = new uint256[](w.length);
        for (uint256 i = 0; i < r.length; i++) {
            dr[i] = r[i];
            dw[i] = w[i];
        }
        dr[k] = r[k] * ROOM_FACTOR > AYC_READ_GAS_MAX ? AYC_READ_GAS_MAX : r[k] * ROOM_FACTOR;
        dw[k] = w[k] * ROOM_FACTOR > AYC_WRITE_GAS_MAX ? AYC_WRITE_GAS_MAX : w[k] * ROOM_FACTOR;
    }

    /// @dev What a listing requires: the figure of the first venue, in listing order with the new venue last,
    /// whose doubling does not fit, or the largest figure when every venue can be doubled on its own
    function _roomNeeded(uint256[] memory r, uint256[] memory w) internal pure returns (uint256 largest) {
        for (uint256 k = 0; k < r.length; k++) {
            (uint256[] memory dr, uint256[] memory dw) = _doubledAt(r, w, k);
            uint256 needed = _needed(_worst(dr, dw));
            if (needed > TX_GAS) return needed;
            if (needed > largest) largest = needed;
        }
    }

    function _roomFits(uint256[] memory r, uint256[] memory w) internal pure returns (bool) {
        return _roomNeeded(r, w) <= TX_GAS;
    }

    /// @dev The figure with the venues at the two indices doubled together
    function _pairNeeded(uint256[] memory r, uint256[] memory w, uint256 a, uint256 b) internal pure returns (uint256) {
        (uint256[] memory ar, uint256[] memory aw) = _doubledAt(r, w, a);
        (uint256[] memory dr, uint256[] memory dw) = _doubledAt(ar, aw, b);
        return _needed(_worst(dr, dw));
    }

    /// @dev The mark bound alone admits twelve default venues and the room rule eleven, so the hard cap of ten is
    /// what limits a listing at the default caps. Ten default venues need 13,828,620 gas of 16,777,216; with one
    /// doubled 15,106,643, two 16,384,667, three do not fit (17,662,691)
    function test_model_theMarkBoundAdmitsTwelveAndTheRoomRuleElevenDefaultVenues() public pure {
        for (uint256 n = 1; n <= 13; n++) {
            (uint256[] memory r, uint256[] memory w) = _defaults(n);
            assertEq(_needed(_worst(r, w)) <= TX_GAS, n <= 12, "the plain mark bound admits twelve");
            assertEq(_roomFits(r, w), n <= 11, "the room rule admits eleven");
        }
        (uint256[] memory r10, uint256[] memory w10) = _defaults(10);
        assertEq(_needed(_worst(r10, w10)), 13_828_620, "ten venues");
        assertEq(_roomNeeded(r10, w10), 15_106_643, "ten venues, any one doubled");
        assertEq(_pairNeeded(r10, w10, 0, 1), 16_384_667, "ten venues, two doubled together");
        (uint256[] memory a, uint256[] memory b) = _doubledAt(r10, w10, 0);
        (a, b) = _doubledAt(a, b, 1);
        (a, b) = _doubledAt(a, b, 2);
        assertEq(_needed(_worst(a, b)), 17_662_691, "ten venues, three doubled together, do not fit");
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
        _listRevert(AYC_READ_GAS_MIN, AYC_WRITE_GAS_MAX + 1, _writeRange(AYC_WRITE_GAS_MAX + 1));
        _listRevert(AYC_READ_GAS_MIN, 0, _writeRange(0));
        assertEq(core.adapterCount(), 1);
    }

    /// @dev Both maxima are accepted for one venue, which the room rule leaves with no room to raise
    function test_listAdapter_theMaximumCapsAreAcceptedForOneVenue() public {
        _list(AYC_READ_GAS_MAX, AYC_WRITE_GAS_MAX);
        assertEq(core.adapterCount(), 1);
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

    /// @dev Ten default venues are listed and the eleventh is refused by the hard cap, which comes before any gas
    /// bound: eleven default venues would fit the bound and the room rule
    function test_room_tenDefaultVenuesAreListedAndTheEleventhIsRefused() public {
        for (uint256 i = 0; i < MAX_VENUES; i++) {
            _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        }
        assertEq(core.adapterCount(), MAX_VENUES);
        (uint256[] memory r11, uint256[] memory w11) = _defaults(MAX_VENUES + 1);
        assertTrue(_roomFits(r11, w11), "fixture: the eleventh would fit the room rule");
        GasScriptedVenue eleventh = new GasScriptedVenue(address(core), address(asset));
        DataTypes.AdmissionParams memory params = _params(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueLimitReached.selector, MAX_VENUES));
        core.listAdapter(address(eleventh), params);
        // A delisting frees a place
        core.delistAdapter(address(venues[0]));
        core.listAdapter(address(eleventh), params);
        assertEq(core.adapterCount(), MAX_VENUES);
    }

    /// @dev A listing that fits the plain mark bound but leaves a venue no room to double is refused with the
    /// room error and the model's figure: three venues with a 900,000 read cap fit, a fourth fits too, and then
    /// no venue could be doubled
    function test_room_aListingThatPassesThePlainBoundButLeavesNoRoomIsRefused() public {
        for (uint256 i = 0; i < 3; i++) {
            _venue(0, 900_000, AYC_WRITE_GAS_MIN);
        }
        reads.push(900_000);
        writes.push(AYC_WRITE_GAS_MIN);
        assertLe(_needed(_worst(reads, writes)), TX_GAS, "fixture: the fourth fits the plain bound");
        assertFalse(_roomFits(reads, writes), "fixture: no venue could then be doubled");
        GasScriptedVenue fourth = new GasScriptedVenue(address(core), address(asset));
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NoRaiseRoom.selector, _roomNeeded(reads, writes), TX_GAS));
        core.listAdapter(address(fourth), _params(0, 900_000, AYC_WRITE_GAS_MIN));
    }

    /// @dev The room is checked for each venue, not only the new one: a listing that leaves the new venue room to
    /// double but takes it from a venue listed earlier is refused. Nine default venues are listed, one is raised to
    /// twice its caps (the raise keeps the plain bound), and a tenth default venue would leave that raised venue no
    /// room to double again
    function test_room_aListingThatTakesRoomFromAnEarlierVenueIsRefused() public {
        for (uint256 i = 0; i < MAX_VENUES - 1; i++) {
            _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        }
        core.raiseAdapterGasCaps(address(venues[0]), ROOM_FACTOR * AYC_READ_GAS_MIN, ROOM_FACTOR * AYC_WRITE_GAS_MIN);
        reads[0] = ROOM_FACTOR * AYC_READ_GAS_MIN;
        writes[0] = ROOM_FACTOR * AYC_WRITE_GAS_MIN;
        reads.push(AYC_READ_GAS_MIN);
        writes.push(AYC_WRITE_GAS_MIN);
        (uint256[] memory dr, uint256[] memory dw) = _doubledAt(reads, writes, MAX_VENUES - 1);
        assertLe(_needed(_worst(dr, dw)), TX_GAS, "fixture: the new venue has room to double");
        (dr, dw) = _doubledAt(reads, writes, 0);
        assertGt(_needed(_worst(dr, dw)), TX_GAS, "fixture: the raised venue does not");
        GasScriptedVenue tenth = new GasScriptedVenue(address(core), address(asset));
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NoRaiseRoom.selector, _roomNeeded(reads, writes), TX_GAS));
        core.listAdapter(address(tenth), _params(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN));
    }

    /// @dev With ten venues listed each can be doubled on its own, two together fit, and a third doubling reverts on
    /// the plain mark bound with the model's figure, leaving the venue as it was
    function test_room_withTenVenuesEachCanBeDoubledAloneAndTwoTogetherButNotThree() public {
        for (uint256 i = 0; i < MAX_VENUES; i++) {
            _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        }
        for (uint256 i = 0; i < MAX_VENUES; i++) {
            uint256 snap = vm.snapshotState();
            core.raiseAdapterGasCaps(
                address(venues[i]), ROOM_FACTOR * AYC_READ_GAS_MIN, ROOM_FACTOR * AYC_WRITE_GAS_MIN
            );
            assertEq(core.admissionParams(address(venues[i])).readGas, ROOM_FACTOR * AYC_READ_GAS_MIN);
            vm.revertToState(snap);
        }
        for (uint256 i = 0; i < 2; i++) {
            core.raiseAdapterGasCaps(
                address(venues[i]), ROOM_FACTOR * AYC_READ_GAS_MIN, ROOM_FACTOR * AYC_WRITE_GAS_MIN
            );
            reads[i] = ROOM_FACTOR * AYC_READ_GAS_MIN;
            writes[i] = ROOM_FACTOR * AYC_WRITE_GAS_MIN;
        }
        assertLe(_needed(_worst(reads, writes)), TX_GAS, "two doubled together fit ten venues");
        reads[2] = ROOM_FACTOR * AYC_READ_GAS_MIN;
        writes[2] = ROOM_FACTOR * AYC_WRITE_GAS_MIN;
        vm.expectRevert(
            abi.encodeWithSelector(Errors.AYC__GasBudgetTooLarge.selector, _needed(_worst(reads, writes)), TX_GAS)
        );
        core.raiseAdapterGasCaps(address(venues[2]), ROOM_FACTOR * AYC_READ_GAS_MIN, ROOM_FACTOR * AYC_WRITE_GAS_MIN);
        assertEq(core.admissionParams(address(venues[2])).readGas, AYC_READ_GAS_MIN, "the refused raise moved nothing");
    }

    /// @dev The raise path keeps the plain bound, so the reserved room can be used past the factor: one venue of
    /// ten raised to three times its read cap is accepted, although a listing at those caps would not be
    function test_room_aRaisePastTheRoomIsAcceptedWhileThePlainBoundHolds() public {
        for (uint256 i = 0; i < MAX_VENUES; i++) {
            _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        }
        reads[0] = 3 * AYC_READ_GAS_MIN;
        assertLe(_needed(_worst(reads, writes)), TX_GAS, "fixture: the plain bound holds");
        assertFalse(_roomFits(reads, writes), "fixture: the room rule would refuse a listing at these caps");
        core.raiseAdapterGasCaps(address(venues[0]), 3 * AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        assertEq(core.admissionParams(address(venues[0])).readGas, 3 * AYC_READ_GAS_MIN);
    }

    /// @dev A bigger venue takes more of the budget: one venue at the maximum caps leaves room for fewer others,
    /// and the room rule counts it at its maximum, not above
    function test_bound_aHeavyVenueLeavesRoomForFewerOthers() public {
        _venue(0, AYC_READ_GAS_MAX, AYC_WRITE_GAS_MAX);
        uint256 listed = 1;
        while (true) {
            reads.push(AYC_READ_GAS_MIN);
            writes.push(AYC_WRITE_GAS_MIN);
            bool fits = _roomFits(reads, writes);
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
        assertLt(listed, MAX_VENUES, "fewer than ten venues fit beside one at the maximum");
        GasScriptedVenue extra = new GasScriptedVenue(address(core), address(asset));
        reads.push(AYC_READ_GAS_MIN);
        writes.push(AYC_WRITE_GAS_MIN);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NoRaiseRoom.selector, _roomNeeded(reads, writes), TX_GAS));
        core.listAdapter(address(extra), _params(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN));
    }

    /// @dev With ten venues listed, the largest read cap one raise may reach, found by the model, is accepted, and
    /// one gas more is refused with the model's figure
    function test_bound_aRaiseIsAcceptedAtTheLargestFittingReadCapAndRefusedAboveIt() public {
        for (uint256 i = 0; i < MAX_VENUES; i++) {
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

    /// @dev The mark does not read the withdrawal cap, so raising every venue's write cap to the maximum never
    /// meets the bound
    function test_bound_aWriteCapRaiseNeverMeetsTheMarkBound() public {
        for (uint256 i = 0; i < MAX_VENUES; i++) {
            _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        }
        for (uint256 i = 0; i < MAX_VENUES; i++) {
            core.raiseAdapterGasCaps(address(venues[i]), AYC_READ_GAS_MIN, AYC_WRITE_GAS_MAX);
            assertEq(core.admissionParams(address(venues[i])).writeGas, AYC_WRITE_GAS_MAX);
        }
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
        assertEq(fundFloor, _ceil64(2 * reads[0] + 2 * writes[0]), "fund floor, the first venue's calls");
        assertEq(markFloor, _ceil64(_sumReads(reads, 4)), "mark floor");
        assertEq(raiseFloor, _ceil64(_sumReads(reads, 3)), "write-down floor");
    }

    function test_floors_followTheCapsOfEachVenue() public {
        _venue(0, 450_000, 900_000);
        _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        _assertFloorsEqualTheModel();
    }

    /// @dev A raise moves the mark and write-down floors, which read every venue, and the floors never use the
    /// compiled defaults. The payout floor is the first venue's, so a raise of the second venue leaves it as it was
    function test_floors_moveWithARaise() public {
        _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        (uint256 fundBefore, uint256 markBefore, uint256 raiseBefore) = _reportedFloors();
        core.raiseAdapterGasCaps(address(venues[1]), 500_000, 1_100_000);
        reads[1] = 500_000;
        writes[1] = 1_100_000;
        (uint256 fundAfter, uint256 markAfter, uint256 raiseAfter) = _reportedFloors();
        assertGt(markAfter, markBefore);
        assertGt(raiseAfter, raiseBefore);
        assertEq(fundAfter, fundBefore, "the payout floor is the first venue's");
        _assertFloorsEqualTheModel();
    }

    /// @dev For any venue count and any caps in the range, every floor equals the model's sum. A venue the bound
    /// or the room rule refuses is left out, so the set the library holds is the set the model sees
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
            } else if (!_roomFits(reads, writes)) {
                vm.expectRevert(
                    abi.encodeWithSelector(Errors.AYC__NoRaiseRoom.selector, _roomNeeded(reads, writes), TX_GAS)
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
        bytes4[4] memory views = [
            IBaseAYCAdapter.metaVifi.selector,
            IBaseAYCAdapter.usdc.selector,
            IBaseAYCAdapter.isSynchronous.selector,
            IBaseAYCAdapter.valuationRoundingBound.selector
        ];
        for (uint256 i = 0; i < views.length; i++) {
            GasScriptedVenue v = new GasScriptedVenue(address(core), address(asset));
            v.script(views[i], GasScriptedVenue.Mode.Spend, HEAVY_READ);
            core.listAdapter(address(v), _params(0, RAISED_READ, AYC_WRITE_GAS_MIN));
            assertEq(core.adapterCount(), 1, "the heavy view was read under the venue's own cap");
            core.delistAdapter(address(v));
        }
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
