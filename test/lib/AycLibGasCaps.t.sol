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

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";

import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";

import {DataTypes} from "src/utils/DataTypes.sol";

import {Errors} from "src/utils/Errors.sol";

import {AycLibHarness} from "test/utils/AycLibHarness.sol";

import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";

import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";

/// @notice Each venue has its own read and withdrawal gas caps, set at listing inside a compiled range and raised
/// only by the Curator, and the venue set must fit one transaction. The model of the budgets is restated here from
/// the call counts of each path, not read from the library.
contract AycLibGasCapsTest is Test {
    uint256 internal constant TX_GAS = 16_777_216; // 2^24, the per-transaction gas cap
    // The bound's constants, restated: a fixed overhead and one a venue, the frames from the vault to the floor
    // check, the caller's relay frames, the capped calls of one venue read and the vault's passes over the venues
    uint256 internal constant OVERHEAD = 150_000;
    uint256 internal constant VENUE_OVERHEAD = 40_000;
    uint256 internal constant MARK_FRAMES = 6;
    uint256 internal constant RELAY_FRAMES = 3;
    uint256 internal constant VALUE_READS = 3;
    uint256 internal constant PRE_PASSES = 2;
    uint256 internal constant POST_PASSES = 2;
    uint256 internal constant HELD = 100e6;
    uint256 internal constant PAY = 50e6;
    // The most venues the registry holds
    uint256 internal constant MAX_VENUES = 4;
    // The factor a listing leaves room to raise each venue's caps by, one venue at a time
    uint256 internal constant ROOM_FACTOR = 2;

    bytes4 internal constant VALUATION = IBaseAYCAdapter.valuationInUSDC.selector;
    bytes4 internal constant PRICE = IBaseAYCAdapter.priceUpdatedAt.selector;
    bytes4 internal constant LIQUIDITY = IBaseAYCAdapter.withdrawableNow.selector;
    bytes4 internal constant PRINCIPAL = IBaseAYCAdapter.principal.selector;
    bytes4 internal constant WITHDRAW = IBaseAYCAdapter.withdrawExact.selector;

    // The launch venues' caps from config.toml: twice the heaviest measured call at the pinned block and at the
    // chain head, rounded up to 10,000
    uint256 internal constant PRIME_READ = 280_000;
    uint256 internal constant PRIME_WRITE = 690_000;
    uint256 internal constant SUSDS_READ = 70_000;
    uint256 internal constant SUSDS_WRITE = 260_000;
    // The gas a floor probe starts the call with, below the smallest floor any listed set can have (a mark over one
    // venue at the compiled minimum reserves 203,175)
    uint256 internal constant PROBE_GAS = 140_000;
    // The largest read cap Prime can be raised to beside sUSDS at its caps, under the plain bound
    uint256 internal constant LAUNCH_LARGEST_RAISE = 915_813;

    // A cap above the suite's caps and a read that costs between the two
    uint256 internal constant RAISED_READ = 340_000;
    uint256 internal constant HEAVY_READ = 320_000;
    uint256 internal constant RAISED_WRITE = 1_200_000;
    uint256 internal constant HEAVY_WRITE = 800_000;

    AdapterAssetMock internal asset;
    AycLibHarness internal metaVifi;
    GasScriptedVenue[] internal venues;
    uint256[] internal reads;
    uint256[] internal writes;

    function setUp() public {
        asset = new AdapterAssetMock();
        metaVifi = new AycLibHarness(IERC20(address(asset)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _params(uint256 cap, uint256 readGas, uint256 writeGas)
        internal
        pure
        returns (DataTypes.AdmissionParams memory)
    {
        return DataTypes.AdmissionParams(cap, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, readGas, writeGas);
    }

    /// @dev Lists a venue with the given caps and, when held is nonzero, deploys that much into it
    function _venue(uint256 held, uint256 readGas, uint256 writeGas) internal returns (GasScriptedVenue v) {
        v = new GasScriptedVenue(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), held);
        metaVifi.listAdapter(address(v), _params(held, readGas, writeGas));
        venues.push(v);
        reads.push(readGas);
        writes.push(writeGas);
        if (held != 0) metaVifi.deployIdle(address(v), held);
    }

    function _call(address target, bytes memory data, uint256 gasLimit) internal returns (bool ok, bytes memory ret) {
        (ok, ret) = target.call{gas: gasLimit}(data);
    }

    function _silentInStatus(GasScriptedVenue v) internal view returns (bool) {
        (, address[] memory unreadable) = metaVifi.aycStatus();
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

    /// @dev A mark costs a venue four reads, the write-down six: two passes of three
    function _sumReads(uint256[] memory r, uint256 perVenue) internal pure returns (uint256 sum) {
        for (uint256 i = 0; i < r.length; i++) {
            sum += perVenue * r[i];
        }
    }

    function _frames(uint256 x, uint256 k) internal pure returns (uint256) {
        for (uint256 i = 0; i < k; i++) {
            x = _ceil64(x);
        }
        return x;
    }

    /// @dev What the bound requires at a transaction's entry with every venue spending its full caps: the larger of
    /// the gas the mark's floor check needs behind the reads before it and the protocol's frames, and the whole of
    /// what the vault's fulfillEpoch uses, wrapped in the caller's relay frames
    function _needed(uint256[] memory r, uint256[] memory) internal pure returns (uint256) {
        uint256 sum;
        for (uint256 i = 0; i < r.length; i++) {
            sum += r[i];
        }
        uint256 overhead = OVERHEAD + VENUE_OVERHEAD * r.length;
        uint256 pre = PRE_PASSES * VALUE_READS * sum;
        uint256 post = POST_PASSES * VALUE_READS * sum;
        uint256 atTheFloor = pre + overhead + _frames(_ceil64(4 * sum) + overhead, MARK_FRAMES);
        uint256 inAll = pre + 4 * sum + post + overhead;
        return _frames(atTheFloor > inAll ? atTheFloor : inAll, RELAY_FRAMES);
    }

    /// @dev The mark's budget over the venue set, which the bound models inside the vault's path to a mark. The
    /// raise's write-down reads six a venue, but its path with the residual read in front of it is nine against the
    /// vault path's sixteen, so the vault path sets the bound. A payout asks one venue at a time and is not in it
    function _worst(uint256[] memory r, uint256[] memory) internal pure returns (uint256) {
        return _sumReads(r, 4);
    }

    function _defaults(uint256 n) internal pure returns (uint256[] memory r, uint256[] memory w) {
        r = new uint256[](n);
        w = new uint256[](n);
        for (uint256 i = 0; i < n; i++) {
            r[i] = TEST_READ_GAS;
            w[i] = TEST_WRITE_GAS;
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
            uint256 needed = _needed(dr, dw);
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
        return _needed(dr, dw);
    }

    /// @dev The bound by arithmetic, with every venue spending its full caps in every read, at the suite's caps
    /// (300,000 read, 750,000 withdrawal): three venues fit one transaction and four do not, and with any one venue's
    /// caps doubled two fit and three do not. Five such venues need 25,528,027 gas. One venue alone can have a read
    /// cap of about 988,000 gas under the plain bound and 494,156 with room to double
    function test_model_theBoundAdmitsThreeVenuesAtTheSuiteCapsAndTheRoomRuleTwo() public pure {
        for (uint256 n = 1; n <= 5; n++) {
            (uint256[] memory r, uint256[] memory w) = _defaults(n);
            assertEq(_needed(r, w) <= TX_GAS, n <= 3, "the plain bound admits three");
            assertEq(_roomFits(r, w), n <= 2, "the room rule admits two");
        }
        (uint256[] memory r2, uint256[] memory w2) = _defaults(2);
        (uint256[] memory r3, uint256[] memory w3) = _defaults(3);
        (uint256[] memory r4, uint256[] memory w4) = _defaults(4);
        (uint256[] memory r5, uint256[] memory w5) = _defaults(5);
        assertEq(_needed(r3, w3), 15_379_721, "three venues");
        assertEq(_needed(r4, w4), 20_453_874, "four venues");
        assertEq(_needed(r5, w5), 25_528_027, "five venues");
        assertEq(_roomNeeded(r2, w2), 15_337_785, "two venues, any one doubled");
        assertEq(_roomNeeded(r3, w3), 20_411_939, "three venues, any one doubled");
        assertEq(_pairNeeded(r2, w2, 0, 1), 20_370_004, "two venues, both doubled, do not fit");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Listing: the range                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The compiled range: the floors admit a venue lighter than the launch venues, the maxima are the ceiling
    function test_constants_theCompiledRange() public pure {
        assertEq(AYC_READ_GAS_MIN, 50_000);
        assertEq(AYC_WRITE_GAS_MIN, 150_000);
        assertEq(AYC_READ_GAS_MAX, 1_200_000);
        assertEq(AYC_WRITE_GAS_MAX, 3_000_000);
    }

    function _list(uint256 readGas, uint256 writeGas) internal {
        GasScriptedVenue v = new GasScriptedVenue(address(metaVifi), address(asset));
        metaVifi.listAdapter(address(v), _params(0, readGas, writeGas));
    }

    /// @dev Lists a fresh venue and expects the exact revert, with the venue built before the expectation
    function _listRevert(uint256 readGas, uint256 writeGas, bytes memory expected) internal {
        GasScriptedVenue v = new GasScriptedVenue(address(metaVifi), address(asset));
        vm.expectRevert(expected);
        metaVifi.listAdapter(address(v), _params(0, readGas, writeGas));
    }

    function _readRange(uint256 gas) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(Errors.AYC__ReadGasOutOfRange.selector, gas);
    }

    function _writeRange(uint256 gas) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(Errors.AYC__WriteGasOutOfRange.selector, gas);
    }

    function test_listAdapter_readGasRange() public {
        _listRevert(AYC_READ_GAS_MIN - 1, TEST_WRITE_GAS, _readRange(AYC_READ_GAS_MIN - 1));
        _list(AYC_READ_GAS_MIN, TEST_WRITE_GAS);
        _list(RAISED_READ, TEST_WRITE_GAS);
        _listRevert(AYC_READ_GAS_MAX + 1, TEST_WRITE_GAS, _readRange(AYC_READ_GAS_MAX + 1));
        _listRevert(0, TEST_WRITE_GAS, _readRange(0));
        assertEq(metaVifi.adapterCount(), 2);
    }

    function test_listAdapter_writeGasRange() public {
        _listRevert(TEST_READ_GAS, AYC_WRITE_GAS_MIN - 1, _writeRange(AYC_WRITE_GAS_MIN - 1));
        _list(TEST_READ_GAS, AYC_WRITE_GAS_MIN);
        _list(TEST_READ_GAS, AYC_WRITE_GAS_MAX);
        _listRevert(TEST_READ_GAS, AYC_WRITE_GAS_MAX + 1, _writeRange(AYC_WRITE_GAS_MAX + 1));
        _listRevert(TEST_READ_GAS, 0, _writeRange(0));
        assertEq(metaVifi.adapterCount(), 2);
    }

    /// @dev The lightest caps the range admits are listed as they are and are what the venue is read under
    function test_listAdapter_theCompiledMinimaAreListedAsTheyAre() public {
        GasScriptedVenue v = _venue(0, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN);
        DataTypes.AdmissionParams memory stored = metaVifi.admissionParams(address(v));
        assertEq(stored.readGas, 50_000);
        assertEq(stored.writeGas, 150_000);
    }

    /// @dev The compiled maximum of a read cap cannot be listed: the largest read cap one venue can have alone is
    /// the room edge, one gas above which the listing reverts with the room error and the model's figure
    function test_listAdapter_theLargestReadCapOfOneVenueIsTheRoomEdge() public {
        uint256 best = TEST_READ_GAS;
        reads.push(0);
        writes.push(TEST_WRITE_GAS);
        for (uint256 g = TEST_READ_GAS; g <= AYC_READ_GAS_MAX; g += 1_000) {
            reads[0] = g;
            if (!_roomFits(reads, writes)) break;
            best = g;
        }
        for (uint256 g = best; g <= AYC_READ_GAS_MAX; g++) {
            reads[0] = g;
            if (!_roomFits(reads, writes)) break;
            best = g;
        }
        assertEq(best, 494_156, "the model's room edge for one venue");
        reads[0] = best + 1;
        GasScriptedVenue v = new GasScriptedVenue(address(metaVifi), address(asset));
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NoRaiseRoom.selector, _roomNeeded(reads, writes), TX_GAS));
        metaVifi.listAdapter(address(v), _params(0, best + 1, TEST_WRITE_GAS));
        reads[0] = best;
        _venue(0, best, TEST_WRITE_GAS);
        assertEq(metaVifi.adapterCount(), 1);
    }

    function test_listAdapter_storesTheCaps() public {
        GasScriptedVenue v = _venue(0, 450_000, 900_000);
        DataTypes.AdmissionParams memory stored = metaVifi.admissionParams(address(v));
        assertEq(stored.readGas, 450_000);
        assertEq(stored.writeGas, 900_000);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The raise: raise only                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_raise_raisesBothCapsAndEmitsTheOldAndNewValues() public {
        GasScriptedVenue v = _venue(0, TEST_READ_GAS, TEST_WRITE_GAS);
        vm.expectEmit(true, false, false, true, address(metaVifi));
        emit IAYCRegistry.AdapterGasCapsRaised(address(v), TEST_READ_GAS, 450_000, TEST_WRITE_GAS, 900_000);
        metaVifi.raiseAdapterGasCaps(address(v), 450_000, 900_000);
        DataTypes.AdmissionParams memory stored = metaVifi.admissionParams(address(v));
        assertEq(stored.readGas, 450_000);
        assertEq(stored.writeGas, 900_000);
        assertEq(stored.exposureCap, 0, "the rest of the row is untouched");
        assertEq(stored.maxAge, 21 days);
    }

    function test_raise_anEqualValueLeavesThatCapAsItIs() public {
        GasScriptedVenue v = _venue(0, 450_000, 900_000);
        metaVifi.raiseAdapterGasCaps(address(v), 450_000, 1_000_000);
        assertEq(metaVifi.admissionParams(address(v)).readGas, 450_000, "read stays");
        assertEq(metaVifi.admissionParams(address(v)).writeGas, 1_000_000, "write raised alone");
        metaVifi.raiseAdapterGasCaps(address(v), 500_000, 1_000_000);
        assertEq(metaVifi.admissionParams(address(v)).readGas, 500_000, "read raised alone");
        // Both equal changes nothing, which reverts
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NothingToStep.selector, address(v)));
        metaVifi.raiseAdapterGasCaps(address(v), 500_000, 1_000_000);
    }

    function test_raise_aLowerValueRevertsForEitherCap() public {
        GasScriptedVenue v = _venue(0, 450_000, 900_000);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.AYC__GasCapLowered.selector, address(v), 450_000, 900_000, 449_999, 900_000)
        );
        metaVifi.raiseAdapterGasCaps(address(v), 449_999, 900_000);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.AYC__GasCapLowered.selector, address(v), 450_000, 900_000, 450_000, 899_999)
        );
        metaVifi.raiseAdapterGasCaps(address(v), 450_000, 899_999);
        // One cap up does not excuse the other falling
        vm.expectRevert(
            abi.encodeWithSelector(Errors.AYC__GasCapLowered.selector, address(v), 450_000, 900_000, 500_000, 800_000)
        );
        metaVifi.raiseAdapterGasCaps(address(v), 500_000, 800_000);
    }

    /// @dev One below the compiled minimum is below the venue's own cap, so it reads as lowered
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
        metaVifi.raiseAdapterGasCaps(address(v), AYC_READ_GAS_MIN - 1, AYC_WRITE_GAS_MIN);
    }

    function test_raise_theHardMaximumIsTheLimit() public {
        GasScriptedVenue v = _venue(0, TEST_READ_GAS, TEST_WRITE_GAS);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__ReadGasOutOfRange.selector, AYC_READ_GAS_MAX + 1));
        metaVifi.raiseAdapterGasCaps(address(v), AYC_READ_GAS_MAX + 1, TEST_WRITE_GAS);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__WriteGasOutOfRange.selector, AYC_WRITE_GAS_MAX + 1));
        metaVifi.raiseAdapterGasCaps(address(v), TEST_READ_GAS, AYC_WRITE_GAS_MAX + 1);
        // The write cap is not in the mark bound, so its maximum is accepted; the read maximum is over the bound
        metaVifi.raiseAdapterGasCaps(address(v), TEST_READ_GAS, AYC_WRITE_GAS_MAX);
        assertEq(metaVifi.admissionParams(address(v)).writeGas, AYC_WRITE_GAS_MAX);
        reads[0] = AYC_READ_GAS_MAX;
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__GasBudgetTooLarge.selector, _needed(reads, writes), TX_GAS));
        metaVifi.raiseAdapterGasCaps(address(v), AYC_READ_GAS_MAX, AYC_WRITE_GAS_MAX);
    }

    function test_raise_anUnlistedVenueReverts() public {
        GasScriptedVenue stranger = new GasScriptedVenue(address(metaVifi), address(asset));
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NotListed.selector, address(stranger)));
        metaVifi.raiseAdapterGasCaps(address(stranger), 450_000, 900_000);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  The bound on the venue set                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Two suite-cap venues are listed and the third is refused for want of room, with the model's figure. The
    /// third fits the plain bound (15,379,721 gas), so the refusal is the room rule's. A delisting frees the place.
    /// The registry's limit of four is above what the bound admits at the suite caps, so no listing here meets it
    function test_room_twoSuiteCapVenuesAreListedAndTheThirdIsRefusedForRoom() public {
        for (uint256 i = 0; i < 2; i++) {
            _venue(0, TEST_READ_GAS, TEST_WRITE_GAS);
        }
        assertEq(metaVifi.adapterCount(), 2);
        (uint256[] memory r3, uint256[] memory w3) = _defaults(3);
        assertLe(_needed(r3, w3), TX_GAS, "fixture: the third fits the plain bound");
        GasScriptedVenue third = new GasScriptedVenue(address(metaVifi), address(asset));
        DataTypes.AdmissionParams memory params = _params(0, TEST_READ_GAS, TEST_WRITE_GAS);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NoRaiseRoom.selector, _roomNeeded(r3, w3), TX_GAS));
        metaVifi.listAdapter(address(third), params);
        metaVifi.delistAdapter(address(venues[0]));
        metaVifi.listAdapter(address(third), params);
        assertEq(metaVifi.adapterCount(), 2);
    }

    /// @dev A listing that fails the plain bound reports the bound, before the room rule is asked: one venue at the
    /// compiled maximum read cap needs 20,328,069 gas
    function test_room_aListingOverThePlainBoundReportsTheBound() public {
        reads.push(AYC_READ_GAS_MAX);
        writes.push(TEST_WRITE_GAS);
        assertEq(_needed(reads, writes), 20_328_069);
        _listRevert(
            AYC_READ_GAS_MAX,
            TEST_WRITE_GAS,
            abi.encodeWithSelector(Errors.AYC__GasBudgetTooLarge.selector, 20_328_069, TX_GAS)
        );
    }

    /// @dev The room is checked for each venue, not only the new one: a listing that leaves the new venue room to
    /// double but takes it from a venue listed earlier is refused. One venue is raised to a read cap of 380,000
    /// (alone it fits under the plain bound), and a second suite-cap venue would leave the first no room to double,
    /// although the new venue could double
    function test_room_aListingThatTakesRoomFromAnEarlierVenueIsRefused() public {
        _venue(0, TEST_READ_GAS, TEST_WRITE_GAS);
        metaVifi.raiseAdapterGasCaps(address(venues[0]), 380_000, TEST_WRITE_GAS);
        reads[0] = 380_000;
        reads.push(TEST_READ_GAS);
        writes.push(TEST_WRITE_GAS);
        (uint256[] memory dr, uint256[] memory dw) = _doubledAt(reads, writes, 1);
        assertLe(_needed(dr, dw), TX_GAS, "fixture: the new venue has room to double");
        (dr, dw) = _doubledAt(reads, writes, 0);
        assertGt(_needed(dr, dw), TX_GAS, "fixture: the raised venue does not");
        GasScriptedVenue second = new GasScriptedVenue(address(metaVifi), address(asset));
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NoRaiseRoom.selector, _roomNeeded(reads, writes), TX_GAS));
        metaVifi.listAdapter(address(second), _params(0, TEST_READ_GAS, TEST_WRITE_GAS));
    }

    /// @dev With two venues listed each can be doubled on its own, and doubling the second after the first reverts
    /// on the plain bound with the model's figure (20,370,004 gas), leaving the venue as it was
    function test_room_withTwoVenuesEachCanBeDoubledAloneButNotBoth() public {
        for (uint256 i = 0; i < 2; i++) {
            _venue(0, TEST_READ_GAS, TEST_WRITE_GAS);
        }
        for (uint256 i = 0; i < 2; i++) {
            uint256 snap = vm.snapshotState();
            metaVifi.raiseAdapterGasCaps(address(venues[i]), ROOM_FACTOR * TEST_READ_GAS, ROOM_FACTOR * TEST_WRITE_GAS);
            assertEq(metaVifi.admissionParams(address(venues[i])).readGas, ROOM_FACTOR * TEST_READ_GAS);
            vm.revertToState(snap);
        }
        metaVifi.raiseAdapterGasCaps(address(venues[0]), ROOM_FACTOR * TEST_READ_GAS, ROOM_FACTOR * TEST_WRITE_GAS);
        reads[0] = ROOM_FACTOR * TEST_READ_GAS;
        reads[1] = ROOM_FACTOR * TEST_READ_GAS;
        assertEq(_needed(reads, writes), 20_370_004);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__GasBudgetTooLarge.selector, 20_370_004, TX_GAS));
        metaVifi.raiseAdapterGasCaps(address(venues[1]), ROOM_FACTOR * TEST_READ_GAS, ROOM_FACTOR * TEST_WRITE_GAS);
        assertEq(metaVifi.admissionParams(address(venues[1])).readGas, TEST_READ_GAS, "the refused raise moved nothing");
    }

    /// @dev The raise path keeps the plain bound, so the reserved room can be used past the factor: one venue of
    /// two raised to 600,000 (twice its read cap) is accepted at 15,337,785, and one to 640,000 at 16,008,747, both
    /// under the bound although a listing at 640,000 would not have room
    function test_room_aRaisePastTheRoomIsAcceptedWhileThePlainBoundHolds() public {
        for (uint256 i = 0; i < 2; i++) {
            _venue(0, TEST_READ_GAS, TEST_WRITE_GAS);
        }
        reads[0] = 640_000;
        assertLe(_needed(reads, writes), TX_GAS, "fixture: the plain bound holds");
        assertFalse(_roomFits(reads, writes), "fixture: the room rule would refuse a listing at these caps");
        metaVifi.raiseAdapterGasCaps(address(venues[0]), 640_000, TEST_WRITE_GAS);
        assertEq(metaVifi.admissionParams(address(venues[0])).readGas, 640_000);
    }

    /// @dev One venue at the room edge (494,156) leaves no room for a second venue
    function test_bound_aHeavyVenueLeavesRoomForNoOthers() public {
        _venue(0, 494_000, TEST_WRITE_GAS);
        reads.push(TEST_READ_GAS);
        writes.push(TEST_WRITE_GAS);
        assertFalse(_roomFits(reads, writes));
        GasScriptedVenue extra = new GasScriptedVenue(address(metaVifi), address(asset));
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NoRaiseRoom.selector, _roomNeeded(reads, writes), TX_GAS));
        metaVifi.listAdapter(address(extra), _params(0, TEST_READ_GAS, TEST_WRITE_GAS));
    }

    /// @dev With two venues listed, the largest read cap one raise may reach, found by the model, is accepted, and
    /// one gas more is refused with the model's figure
    function test_bound_aRaiseIsAcceptedAtTheLargestFittingReadCapAndRefusedAboveIt() public {
        for (uint256 i = 0; i < 2; i++) {
            _venue(0, TEST_READ_GAS, TEST_WRITE_GAS);
        }
        uint256 best = TEST_READ_GAS;
        for (uint256 g = TEST_READ_GAS; g <= AYC_READ_GAS_MAX; g += 1_000) {
            reads[0] = g;
            if (_needed(reads, writes) > TX_GAS) break;
            best = g;
        }
        // The coarse walk finds the edge to within a thousand; walk the last stretch exactly
        for (uint256 g = best; g <= AYC_READ_GAS_MAX; g++) {
            reads[0] = g;
            if (_needed(reads, writes) > TX_GAS) break;
            best = g;
        }
        assertEq(best, 685_813, "the largest read cap of one of two venues");
        metaVifi.raiseAdapterGasCaps(address(venues[0]), best, TEST_WRITE_GAS);
        reads[0] = best + 1;
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__GasBudgetTooLarge.selector, _needed(reads, writes), TX_GAS));
        metaVifi.raiseAdapterGasCaps(address(venues[0]), best + 1, TEST_WRITE_GAS);
        assertEq(metaVifi.admissionParams(address(venues[0])).readGas, best, "the refused raise changed nothing");
    }

    /// @dev The mark does not read the withdrawal cap, so raising every venue's write cap to the maximum never
    /// meets the bound
    function test_bound_aWriteCapRaiseNeverMeetsTheMarkBound() public {
        for (uint256 i = 0; i < 2; i++) {
            _venue(0, TEST_READ_GAS, TEST_WRITE_GAS);
        }
        for (uint256 i = 0; i < 2; i++) {
            metaVifi.raiseAdapterGasCaps(address(venues[i]), TEST_READ_GAS, AYC_WRITE_GAS_MAX);
            assertEq(metaVifi.admissionParams(address(venues[i])).writeGas, AYC_WRITE_GAS_MAX);
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              The launch venues' caps, listed               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _prime() internal returns (GasScriptedVenue) {
        return _venue(0, PRIME_READ, PRIME_WRITE);
    }

    function _susds() internal returns (GasScriptedVenue) {
        return _venue(0, SUSDS_READ, SUSDS_WRITE);
    }

    /// @dev The launch pair at their config.toml caps is listed with room for either to double: the plain figure
    /// is 6,112,050 gas and the figure with one doubled 10,808,788, both under 2^24
    function test_launch_thePairIsListedWithRoomForEitherToDouble() public {
        _prime();
        _susds();
        assertEq(metaVifi.adapterCount(), 2);
        assertEq(_needed(reads, writes), 6_112_050, "the pair");
        assertEq(_roomNeeded(reads, writes), 10_808_788, "the pair, the heaviest one doubled");
        // Prime raised to twice its read cap and sUSDS to twice its own are each accepted on their own
        for (uint256 i = 0; i < 2; i++) {
            uint256 snap = vm.snapshotState();
            metaVifi.raiseAdapterGasCaps(address(venues[i]), 2 * reads[i], 2 * writes[i]);
            vm.revertToState(snap);
        }
    }

    /// @dev Two more venues at the sUSDS caps are listed after the pair, four in all, each with room to double;
    /// the fifth is refused by the venue limit before the bound is asked. The limit of four is what binds, and the
    /// fourth venue is listed through the real listing path
    function test_launch_twoLightVenuesFollowAndTheFifthIsRefusedForTheLimit() public {
        _prime();
        _susds();
        for (uint256 i = 0; i < 2; i++) {
            _venue(0, SUSDS_READ, SUSDS_WRITE);
        }
        assertEq(metaVifi.adapterCount(), 4);
        assertEq(_needed(reads, writes), 8_544_290, "four venues");
        assertEq(_roomNeeded(reads, writes), 13_241_028, "four venues, the heaviest one doubled");
        assertLe(_roomNeeded(reads, writes), TX_GAS);
        GasScriptedVenue fifth = new GasScriptedVenue(address(metaVifi), address(asset));
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueLimitReached.selector, MAX_VENUES));
        metaVifi.listAdapter(address(fifth), _params(0, SUSDS_READ, SUSDS_WRITE));
        metaVifi.delistAdapter(address(venues[3]));
        metaVifi.listAdapter(address(fifth), _params(0, SUSDS_READ, SUSDS_WRITE));
        assertEq(metaVifi.adapterCount(), 4, "a delisting frees the place");
    }

    /// @dev A second venue at Prime's caps is listed beside the pair, with room to double (10,850,723 gas plain,
    /// 15,547,461 with one doubled), and a third is refused for want of room, with the model's figure, although the
    /// plain bound still holds for it (15,589,396 gas)
    function test_launch_aSecondPrimeLikeVenueIsListedAndAThirdIsRefusedForRoom() public {
        _prime();
        _susds();
        _venue(0, PRIME_READ, PRIME_WRITE);
        assertEq(metaVifi.adapterCount(), 3);
        assertEq(_needed(reads, writes), 10_850_723, "three venues");
        assertEq(_roomNeeded(reads, writes), 15_547_461, "three venues, the heaviest one doubled");
        reads.push(PRIME_READ);
        writes.push(PRIME_WRITE);
        assertEq(_needed(reads, writes), 15_589_396, "four venues");
        assertLe(_needed(reads, writes), TX_GAS, "fixture: the fourth fits the plain bound");
        GasScriptedVenue fourth = new GasScriptedVenue(address(metaVifi), address(asset));
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NoRaiseRoom.selector, 20_286_133, TX_GAS));
        metaVifi.listAdapter(address(fourth), _params(0, PRIME_READ, PRIME_WRITE));
        assertEq(metaVifi.adapterCount(), 3);
    }

    /// @dev The heaviest read cap one venue can be raised to beside the other launch venue, found by the model: a
    /// raise to it is accepted and one gas more is refused with the model's figure
    function test_launch_theLargestRaiseOfPrimeBesideSusds() public {
        _prime();
        _susds();
        uint256 best = PRIME_READ;
        for (uint256 g = PRIME_READ; g <= AYC_READ_GAS_MAX; g += 1_000) {
            reads[0] = g;
            if (_needed(reads, writes) > TX_GAS) break;
            best = g;
        }
        for (uint256 g = best; g <= AYC_READ_GAS_MAX; g++) {
            reads[0] = g;
            if (_needed(reads, writes) > TX_GAS) break;
            best = g;
        }
        assertEq(best, LAUNCH_LARGEST_RAISE, "the largest read cap of Prime beside sUSDS");
        metaVifi.raiseAdapterGasCaps(address(venues[0]), best, PRIME_WRITE);
        reads[0] = best + 1;
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__GasBudgetTooLarge.selector, _needed(reads, writes), TX_GAS));
        metaVifi.raiseAdapterGasCaps(address(venues[0]), best + 1, PRIME_WRITE);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                The floors follow the venue caps            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Reads the floor each path reports at a gas limit far below it, for the listed venue set
    function _reportedFloors() internal returns (uint256 fundFloor, uint256 markFloor, uint256 raiseFloor) {
        (bool ok, bytes memory ret) = _call(address(metaVifi), abi.encodeCall(metaVifi.fund, (PAY)), PROBE_GAS);
        assertFalse(ok);
        (, fundFloor) = _floorArgs(ret);
        (ok, ret) = _call(address(metaVifi), abi.encodeCall(metaVifi.markYield, ()), PROBE_GAS);
        assertFalse(ok);
        (, markFloor) = _floorArgs(ret);
        (ok, ret) = _call(address(metaVifi), abi.encodeCall(metaVifi.lowerWatermarksForRaise, (1)), PROBE_GAS);
        assertFalse(ok);
        (, raiseFloor) = _floorArgs(ret);
    }

    function _assertFloorsEqualTheModel() internal {
        (uint256 fundFloor, uint256 markFloor, uint256 raiseFloor) = _reportedFloors();
        assertEq(fundFloor, _ceil64(2 * reads[0] + 2 * writes[0]), "fund floor, the first venue's calls");
        assertEq(markFloor, _ceil64(_sumReads(reads, 4)), "mark floor");
        assertEq(raiseFloor, _ceil64(_sumReads(reads, 6)), "write-down floor, two passes of three reads");
    }

    function test_floors_followTheCapsOfEachVenue() public {
        _venue(0, 330_000, 900_000);
        _venue(0, TEST_READ_GAS, TEST_WRITE_GAS);
        _assertFloorsEqualTheModel();
    }

    /// @dev A raise moves the mark and write-down floors, which read every venue, and the floors never use the
    /// compiled minimums. The payout floor is the first venue's, so a raise of the second venue leaves it as it was
    function test_floors_moveWithARaise() public {
        _venue(0, TEST_READ_GAS, TEST_WRITE_GAS);
        _venue(0, TEST_READ_GAS, TEST_WRITE_GAS);
        (uint256 fundBefore, uint256 markBefore, uint256 raiseBefore) = _reportedFloors();
        metaVifi.raiseAdapterGasCaps(address(venues[1]), 500_000, 1_100_000);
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
        uint256 n = bound(count, 1, MAX_VENUES);
        for (uint256 i = 0; i < n; i++) {
            uint256 r = bound(uint256(keccak256(abi.encode(seed, i, "r"))), AYC_READ_GAS_MIN, AYC_READ_GAS_MAX);
            uint256 w = bound(uint256(keccak256(abi.encode(seed, i, "w"))), AYC_WRITE_GAS_MIN, AYC_WRITE_GAS_MAX);
            GasScriptedVenue v = new GasScriptedVenue(address(metaVifi), address(asset));
            reads.push(r);
            writes.push(w);
            if (_needed(reads, writes) > TX_GAS) {
                vm.expectRevert(
                    abi.encodeWithSelector(Errors.AYC__GasBudgetTooLarge.selector, _needed(reads, writes), TX_GAS)
                );
                metaVifi.listAdapter(address(v), _params(0, r, w));
                reads.pop();
                writes.pop();
            } else if (!_roomFits(reads, writes)) {
                vm.expectRevert(
                    abi.encodeWithSelector(Errors.AYC__NoRaiseRoom.selector, _roomNeeded(reads, writes), TX_GAS)
                );
                metaVifi.listAdapter(address(v), _params(0, r, w));
                reads.pop();
                writes.pop();
            } else {
                metaVifi.listAdapter(address(v), _params(0, r, w));
                venues.push(v);
            }
        }
        if (metaVifi.adapterCount() == 0) return;
        _assertFloorsEqualTheModel();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*          A venue that outgrows its cap, and the remedy     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A venue whose valuation costs more than its read cap reads as silent, so a payout cannot use it.
    /// After the Curator raises the cap it answers again and pays
    function test_heavierVenue_goesSilentThenPaysAfterTheReadCapIsRaised() public {
        GasScriptedVenue v = _venue(HELD, TEST_READ_GAS, TEST_WRITE_GAS);
        v.script(VALUATION, GasScriptedVenue.Mode.Spend, TEST_READ_GAS + 20_000);
        assertTrue(_silentInStatus(v), "the heavier venue is silent");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__VenueCannotPay.selector, 0, PAY, hex""));
        metaVifi.fund(PAY);

        metaVifi.raiseAdapterGasCaps(address(v), 450_000, TEST_WRITE_GAS);
        assertFalse(_silentInStatus(v), "it answers after the raise");
        metaVifi.fund(PAY);
        assertEq(asset.balanceOf(address(metaVifi)), PAY, "and pays");
    }

    function test_heavierWithdrawal_refusesThenPaysAfterTheWriteCapIsRaised() public {
        GasScriptedVenue v = _venue(HELD, TEST_READ_GAS, TEST_WRITE_GAS);
        v.script(WITHDRAW, GasScriptedVenue.Mode.Spend, TEST_WRITE_GAS + 20_000);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__VenueCannotPay.selector, 0, PAY, hex""));
        metaVifi.fund(PAY);

        metaVifi.raiseAdapterGasCaps(address(v), TEST_READ_GAS, 1_000_000);
        metaVifi.fund(PAY);
        assertEq(asset.balanceOf(address(metaVifi)), PAY);
    }

    /// @dev An empty venue whose valuation and principal reads both outgrew the cap cannot be delisted, because
    /// neither read answers. The raise makes them answer, and the delisting works again
    function test_delistAdapter_worksAgainAfterTheCapIsRaised() public {
        GasScriptedVenue v = _venue(0, TEST_READ_GAS, TEST_WRITE_GAS);
        v.script(VALUATION, GasScriptedVenue.Mode.Spend, TEST_READ_GAS + 20_000);
        v.script(PRINCIPAL, GasScriptedVenue.Mode.Spend, TEST_READ_GAS + 20_000);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__UnreadableVenue.selector, address(v)));
        metaVifi.delistAdapter(address(v));
        assertEq(metaVifi.adapterCount(), 1);

        metaVifi.raiseAdapterGasCaps(address(v), 450_000, TEST_WRITE_GAS);
        metaVifi.delistAdapter(address(v));
        assertEq(metaVifi.adapterCount(), 0);
    }

    /// @dev An empty venue whose valuation outgrew the cap while its principal still answers is removed and
    /// retired, with nothing swept, and its value is redeemed once the cap covers the valuation
    function test_delistAdapter_retiresAnEmptyVenueWhoseValuationOutgrewItsCap() public {
        GasScriptedVenue v = _venue(0, TEST_READ_GAS, TEST_WRITE_GAS);
        asset.mint(address(v), 7e6);
        v.script(VALUATION, GasScriptedVenue.Mode.Spend, TEST_READ_GAS + 20_000);

        metaVifi.delistAdapter(address(v));
        assertEq(metaVifi.adapterCount(), 0);
        assertEq(asset.balanceOf(address(v)), 7e6, "nothing was swept");

        v.script(VALUATION, GasScriptedVenue.Mode.Honest, 0);
        uint256 idleBefore = asset.balanceOf(address(metaVifi));
        assertEq(metaVifi.recoverRetiredVenue(address(v)), 7e6);
        assertEq(asset.balanceOf(address(metaVifi)), idleBefore + 7e6);
    }

    /// @dev The principal is read under the venue's whole read cap, as every other read of the venue is
    function test_delistAdapter_readsThePrincipalUnderTheVenuesWholeReadCap() public {
        GasScriptedVenue v = _venue(0, TEST_READ_GAS, TEST_WRITE_GAS);
        v.script(VALUATION, GasScriptedVenue.Mode.Revert, 0);
        v.script(PRINCIPAL, GasScriptedVenue.Mode.Spend, TEST_READ_GAS - 100_000);
        metaVifi.delistAdapter(address(v));
        assertEq(metaVifi.adapterCount(), 0);
    }

    /// @dev A venue that reverts every read, its principal included, proves nothing about itself
    function test_delistAdapter_refusesAVenueWhosePrincipalReadReverts() public {
        GasScriptedVenue v = _venue(0, TEST_READ_GAS, TEST_WRITE_GAS);
        v.scriptReads(GasScriptedVenue.Mode.Revert, 0);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__UnreadableVenue.selector, address(v)));
        metaVifi.delistAdapter(address(v));
        assertEq(metaVifi.adapterCount(), 1);
    }

    /// @dev A venue that answers only when it is given nearly its whole read cap reads as failed to a call that is
    /// short of gas. Such a call never retires a venue that would have answered: it reverts, or it delists the
    /// venue by the ordinary rules, which leaves the address listable
    function test_delistAdapter_aShortCallNeverRetiresAVenueThatWouldAnswer() public {
        GasScriptedVenue v = _venue(0, TEST_READ_GAS, 150_000);
        v.script(VALUATION, GasScriptedVenue.Mode.NeedsGas, TEST_READ_GAS - 20_000);
        bytes memory delist = abi.encodeCall(metaVifi.delistAdapter, (address(v)));
        bytes memory relist = abi.encodeCall(metaVifi.listAdapter, (address(v), _params(0, TEST_READ_GAS, 150_000)));
        uint256 delisted;
        uint256 reverted;
        for (uint256 gasLimit = 100_000; gasLimit <= 500_000; gasLimit += 2_000) {
            uint256 id = vm.snapshotState();
            (bool ok,) = _call(address(metaVifi), delist, gasLimit);
            if (ok) {
                delisted++;
                (bool listable,) = _call(address(metaVifi), relist, 10_000_000);
                assertTrue(listable, "a delisting that went through did not retire the venue");
            } else {
                reverted++;
            }
            vm.revertToState(id);
        }
        assertGt(reverted, 0, "the short calls reverted");
        assertGt(delisted, 0, "and the long calls went through");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*      Every call site uses the venue's own cap              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Each test lists a venue with a raised cap and scripts the call to cost between the suite cap and the
    /// raised one, so it works only if the call site passes that venue's own cap

    function test_site_valuationReadInTheStatus() public {
        GasScriptedVenue v = _venue(HELD, RAISED_READ, TEST_WRITE_GAS);
        v.script(VALUATION, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        assertFalse(_silentInStatus(v));
    }

    function test_site_priceTimeRead() public {
        GasScriptedVenue v = _venue(HELD, RAISED_READ, TEST_WRITE_GAS);
        v.script(PRICE, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        assertFalse(_silentInStatus(v));
    }

    function test_site_principalReadOfAnUntrustedVenue() public {
        GasScriptedVenue v = _venue(0, RAISED_READ, TEST_WRITE_GAS);
        v.script(PRICE, GasScriptedVenue.Mode.Revert, 0);
        v.script(PRINCIPAL, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        assertFalse(_silentInStatus(v), "the empty venue counts: its principal answered");
    }

    function test_site_valuationReadInFund() public {
        GasScriptedVenue v = _venue(HELD, RAISED_READ, TEST_WRITE_GAS);
        v.script(VALUATION, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        metaVifi.fund(PAY);
        assertEq(asset.balanceOf(address(metaVifi)), PAY);
    }

    function test_site_liquidityRead() public {
        GasScriptedVenue first = _venue(HELD, RAISED_READ, TEST_WRITE_GAS);
        _venue(HELD, TEST_READ_GAS, TEST_WRITE_GAS);
        first.setLiquidityCap(40e6);
        first.script(LIQUIDITY, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        vm.expectCall(address(first), abi.encodeCall(first.withdrawExact, (40e6, address(metaVifi))), 1);
        metaVifi.fund(60e6);
    }

    function test_site_withdrawal() public {
        GasScriptedVenue v = _venue(HELD, TEST_READ_GAS, RAISED_WRITE);
        v.script(WITHDRAW, GasScriptedVenue.Mode.Spend, HEAVY_WRITE);
        metaVifi.fund(PAY);
        assertEq(asset.balanceOf(address(metaVifi)), PAY);
    }

    /// @dev The full-pull fallback is a second withdrawal under the same venue cap
    function test_site_fullPullFallback() public {
        GasScriptedVenue v = _venue(HELD, TEST_READ_GAS, RAISED_WRITE);
        uint256 entry = _entryGasOfWithdraw(v, RAISED_WRITE);
        v.script(WITHDRAW, GasScriptedVenue.Mode.FrictionOnPart, entry);
        metaVifi.fund(PAY);
        assertEq(asset.balanceOf(address(metaVifi)), HELD, "the fallback pulled the whole position");
        // One unit more than the venue's own cap refuses the fallback
        asset.burn(address(metaVifi), HELD);
        asset.mint(address(v), HELD);
        v.script(WITHDRAW, GasScriptedVenue.Mode.FrictionOnPart, entry + 1);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__VenueCannotPay.selector, 0, PAY, hex"08c379a0"));
        metaVifi.fund(PAY);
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
        GasScriptedVenue w = new GasScriptedVenue(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), HELD);
        metaVifi.listAdapter(address(w), _params(HELD, RAISED_READ, TEST_WRITE_GAS));
        w.script(PRINCIPAL, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        metaVifi.deployIdle(address(w), HELD);
        assertEq(metaVifi.aycMarked(address(w)), HELD, "the deposit went through");
    }

    function test_site_valuationReadsOfDeployIdle() public {
        GasScriptedVenue w = new GasScriptedVenue(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), HELD);
        metaVifi.listAdapter(address(w), _params(HELD, RAISED_READ, TEST_WRITE_GAS));
        // The read before the deposit and the read after it both cost more than the suite cap
        w.script(VALUATION, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        metaVifi.deployIdle(address(w), HELD);
        assertEq(metaVifi.aycMarked(address(w)), HELD);
    }

    function test_site_postDepositValuationRead() public {
        GasScriptedVenue w = new GasScriptedVenue(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), HELD);
        metaVifi.listAdapter(address(w), _params(HELD, RAISED_READ, TEST_WRITE_GAS));
        // Only the read after the deposit is heavy: the venue turns heavy when it takes the deposit
        w.script(IBaseAYCAdapter.deposit.selector, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        metaVifi.deployIdle(address(w), HELD);
        assertEq(metaVifi.aycMarked(address(w)), HELD);
    }

    function test_site_principalReadInDelistAdapter() public {
        GasScriptedVenue v = _venue(0, RAISED_READ, TEST_WRITE_GAS);
        v.script(PRINCIPAL, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        metaVifi.delistAdapter(address(v));
        assertEq(metaVifi.adapterCount(), 0);
    }

    function test_site_valuationReadInDelistAdapter() public {
        GasScriptedVenue v = _venue(0, RAISED_READ, TEST_WRITE_GAS);
        v.script(VALUATION, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        metaVifi.delistAdapter(address(v));
        assertEq(metaVifi.adapterCount(), 0);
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
            GasScriptedVenue v = new GasScriptedVenue(address(metaVifi), address(asset));
            v.script(views[i], GasScriptedVenue.Mode.Spend, HEAVY_READ);
            metaVifi.listAdapter(address(v), _params(0, RAISED_READ, TEST_WRITE_GAS));
            assertEq(metaVifi.adapterCount(), 1, "the heavy view was read under the venue's own cap");
            metaVifi.delistAdapter(address(v));
        }
    }

    /// @dev The mark's principal read, for an empty venue whose watermark is above its value, runs under the
    /// venue's own cap: when it answers, the empty venue's watermark is cleared
    function test_site_principalReadInTheMark() public {
        GasScriptedVenue v = _venue(0, RAISED_READ, TEST_WRITE_GAS);
        metaVifi.setMarked(address(v), HELD);
        v.script(PRINCIPAL, GasScriptedVenue.Mode.Spend, HEAVY_READ);
        metaVifi.markYield();
        assertEq(metaVifi.aycMarked(address(v)), 0, "the principal read answered, so the empty venue was cleared");
    }
}
