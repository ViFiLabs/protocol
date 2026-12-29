// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";

import {Test} from "@forge-std/Test.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {
    AYC_READ_GAS_MAX,
    AYC_READ_GAS_MIN,
    AYC_WRITE_GAS_MAX,
    AYC_WRITE_GAS_MIN,
    IBaseAYCAdapter
} from "src/interfaces/IBaseAYCAdapter.sol";

import {DataTypes} from "src/utils/DataTypes.sol";

import {Errors} from "src/utils/Errors.sol";

import {AycLibHarness} from "test/utils/AycLibHarness.sol";

import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";

import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice The gas caps on every venue call in `AycLib`, and the floors on the paths that write from a read
/// @dev Venues are `GasScriptedVenue`s: each call the core makes can burn all its gas, revert with a huge
/// payload, or need an exact amount of gas. Every figure is restated here from the measured cold calls and
/// the call counts of each path, not imported from the library.
contract AycLibGasTest is Test {
    // Restated: the transaction gas cap (EIP-7825) and the measured heaviest cold calls on Base
    uint256 internal constant TX_GAS = 16_777_216;
    uint256 internal constant MEASURED_READ = 139_815; // Morpho Prime valuation
    uint256 internal constant MEASURED_WRITE = 341_684; // Morpho Prime withdrawal
    uint256 internal constant HELD = 100e6;
    uint256 internal constant PAY = 50e6;

    bytes4 internal constant VALUATION = IBaseAYCAdapter.valuationInUSDC.selector;
    bytes4 internal constant PRICE = IBaseAYCAdapter.priceUpdatedAt.selector;
    bytes4 internal constant LIQUIDITY = IBaseAYCAdapter.withdrawableNow.selector;
    bytes4 internal constant PRINCIPAL = IBaseAYCAdapter.principal.selector;
    bytes4 internal constant WITHDRAW = IBaseAYCAdapter.withdrawExact.selector;

    AdapterAssetMock internal asset;
    AycLibHarness internal metaVifi;
    GasScriptedVenue[] internal venues;

    function setUp() public {
        asset = new AdapterAssetMock();
        // An open ramp: this suite is about gas, not the cap ramp.
        metaVifi = new AycLibHarness(IERC20(address(asset)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Lists a venue and, when held is nonzero, deploys that much into it. Idle USDC stays zero.
    function _venue(uint256 held) internal returns (GasScriptedVenue v) {
        v = new GasScriptedVenue(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), held);
        metaVifi.listAdapter(
            address(v),
            DataTypes.AdmissionParams(held, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        venues.push(v);
        if (held != 0) metaVifi.deployIdle(address(v), held);
    }

    function _venues(uint256 n) internal {
        for (uint256 i = 0; i < n; i++) {
            _venue(HELD);
        }
    }

    function _call(address target, bytes memory data, uint256 gasLimit) internal returns (bool ok, bytes memory ret) {
        (ok, ret) = target.call{gas: gasLimit}(data);
    }

    function _isFloorRevert(bool ok, bytes memory ret) internal pure returns (bool) {
        return !ok && ret.length >= 4 && bytes4(ret) == Errors.AYC__GasBelowFloor.selector;
    }

    function _isCannotPay(bool ok, bytes memory ret) internal pure returns (bool) {
        return !ok && ret.length >= 4 && bytes4(ret) == Errors.Core__VenueCannotPay.selector;
    }

    function _args(bytes memory ret) internal pure returns (uint256 first, uint256 second) {
        require(ret.length >= 68, "short revert");
        assembly ("memory-safe") {
            first := mload(add(ret, 0x24))
            second := mload(add(ret, 0x44))
        }
    }

    /// @dev What the venue sees as its entry gas when the core forwards exactly the cap
    function _entryGas(GasScriptedVenue v, bytes4 selector) internal returns (uint256 g) {
        v.script(selector, GasScriptedVenue.Mode.ReportGas, 0);
        g = this.entryProbe(v, selector);
        v.script(selector, GasScriptedVenue.Mode.Honest, 0);
    }

    /// @dev The venue call runs one frame down, as the core's does, so the isolated test transaction's own
    /// intrinsic gas does not come out of the gas the venue is given
    function entryProbe(GasScriptedVenue v, bytes4 selector) external returns (uint256 g) {
        if (selector == VALUATION) g = v.valuationInUSDC{gas: TEST_READ_GAS}();
        else if (selector == PRICE) g = v.priceUpdatedAt{gas: TEST_READ_GAS}();
        else if (selector == LIQUIDITY) g = v.withdrawableNow{gas: TEST_READ_GAS}();
        else if (selector == PRINCIPAL) g = v.principal{gas: TEST_READ_GAS}();
        else g = v.withdrawExact{gas: TEST_WRITE_GAS}(0, address(this));
    }

    function _burn(bytes4 selector, uint256 count) internal {
        for (uint256 i = 0; i < count; i++) {
            venues[i].script(selector, GasScriptedVenue.Mode.Burn, 0);
        }
    }

    /// @dev Whether the status read reports the venue as silent
    function _silentInStatus(GasScriptedVenue v) internal view returns (bool) {
        (, address[] memory unreadable) = metaVifi.aycStatus();
        for (uint256 i = 0; i < unreadable.length; i++) {
            if (unreadable[i] == address(v)) return true;
        }
        return false;
    }

    /// @dev What fund requires before it asks a venue: that venue's two reads, a pull and the full-pull fallback,
    /// times 64/63, whatever the number of venues. The retry costs the two reads and one pull
    function _firstAskRequired() internal pure returns (uint256) {
        return ((2 * TEST_READ_GAS + 2 * TEST_WRITE_GAS) * 64 + 62) / 63;
    }

    function _retryRequired() internal pure returns (uint256) {
        return ((2 * TEST_READ_GAS + TEST_WRITE_GAS) * 64 + 62) / 63;
    }

    function _markRequired(uint256 n) internal pure returns (uint256) {
        // Per venue: valuation, price time and a principal read in each of the two places that make one
        return (n * 4 * TEST_READ_GAS * 64 + 62) / 63;
    }

    /// @dev The write-down makes two passes over every venue, each its valuation, its price time and a principal
    function _raiseRequired(uint256 n) internal pure returns (uint256) {
        return (n * 6 * TEST_READ_GAS * 64 + 62) / 63;
    }

    /// @dev One read of every venue's value, three capped calls each, held back by one frame more than the check's own
    function _residualRequired(uint256 n) internal pure returns (uint256) {
        uint256 budget = n * 3 * TEST_READ_GAS;
        return ((((budget * 64 + 62) / 63) * 64) + 62) / 63;
    }

    /// @dev Finds the least gas limit at which the call is not refused by the floor, and checks the refusal one
    /// unit below it: it reports the floor the path computed and the gas it had, one short of it
    function _assertFloor(bytes memory data, uint256 expectedRequired) internal returns (uint256 gStar) {
        uint256 lo = 300_000;
        uint256 hi = TX_GAS;
        uint256 snap = vm.snapshotState();
        (bool okLo, bytes memory retLo) = _call(address(metaVifi), data, lo);
        vm.revertToState(snap);
        assertTrue(_isFloorRevert(okLo, retLo), "a small gas limit is refused by the floor");
        snap = vm.snapshotState();
        (bool okHi, bytes memory retHi) = _call(address(metaVifi), data, hi);
        vm.revertToState(snap);
        assertFalse(_isFloorRevert(okHi, retHi), "the transaction gas cap clears the floor");
        while (hi - lo > 1) {
            uint256 mid = (lo + hi) / 2;
            snap = vm.snapshotState();
            (bool ok, bytes memory ret) = _call(address(metaVifi), data, mid);
            vm.revertToState(snap);
            if (_isFloorRevert(ok, ret)) lo = mid;
            else hi = mid;
        }
        gStar = hi;
        snap = vm.snapshotState();
        (bool okBelow, bytes memory retBelow) = _call(address(metaVifi), data, hi - 1);
        vm.revertToState(snap);
        assertTrue(_isFloorRevert(okBelow, retBelow));
        (uint256 available, uint256 required) = _args(retBelow);
        assertEq(required, expectedRequired, "the floor is the caps' sum times 64/63, rounded up");
        assertEq(available + 1, required, "one unit of gas below the floor is refused, the next is not");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The caps, pinned                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The compiled range admits twice the sUSDS caps with room below, and the suite's own caps sit inside it
    function test_caps_theCompiledRangeAdmitsTheLaunchVenuesAndTheSuiteCaps() public pure {
        assertEq(AYC_READ_GAS_MIN, 50_000);
        assertEq(AYC_WRITE_GAS_MIN, 150_000);
        assertEq(AYC_READ_GAS_MAX, 1_200_000);
        assertEq(AYC_WRITE_GAS_MAX, 3_000_000);
        assertLe(AYC_READ_GAS_MIN, 70_000, "the lightest launch venue's read cap is inside the range");
        assertLe(AYC_WRITE_GAS_MIN, 260_000, "the lightest launch venue's withdrawal cap is inside the range");
        assertGe(TEST_READ_GAS, 2 * MEASURED_READ, "the suite's read cap is at least twice the heaviest cold read");
        assertGe(TEST_WRITE_GAS, 2 * MEASURED_WRITE, "the suite's write cap is at least twice the heaviest withdrawal");
    }

    /// @dev A venue that needs exactly the gas the cap gives it is read. One that needs a unit more is silent
    function test_valuationCap_worksAtTheCapAndReadsSilentAbove() public {
        GasScriptedVenue v = _venue(HELD);
        uint256 g0 = _entryGas(v, VALUATION);
        v.script(VALUATION, GasScriptedVenue.Mode.NeedsGas, g0);
        assertFalse(_silentInStatus(v), "a venue that needs the cap is read");
        v.script(VALUATION, GasScriptedVenue.Mode.NeedsGas, g0 + 1);
        assertTrue(_silentInStatus(v), "a venue that needs a unit more is silent");
    }

    function test_priceUpdatedAtCap_worksAtTheCapAndReadsSilentAbove() public {
        GasScriptedVenue v = _venue(HELD);
        uint256 g0 = _entryGas(v, PRICE);
        v.script(PRICE, GasScriptedVenue.Mode.NeedsGas, g0);
        assertFalse(_silentInStatus(v));
        v.script(PRICE, GasScriptedVenue.Mode.NeedsGas, g0 + 1);
        assertTrue(_silentInStatus(v));
    }

    /// @dev Principal is read only for a venue that is not trusted. An empty venue whose price source fails
    /// counts at zero, trusted, if its principal answers; one whose principal read is cut short is silent
    function test_principalCap_worksAtTheCapAndReadsSilentAbove() public {
        GasScriptedVenue v = _venue(0);
        v.script(PRICE, GasScriptedVenue.Mode.Revert, 0);
        uint256 g0 = _entryGas(v, PRINCIPAL);
        v.script(PRINCIPAL, GasScriptedVenue.Mode.NeedsGas, g0);
        assertFalse(_silentInStatus(v), "a principal read at the cap answers, and the empty venue counts");
        v.script(PRINCIPAL, GasScriptedVenue.Mode.NeedsGas, g0 + 1);
        assertTrue(_silentInStatus(v), "a principal read a unit above the cap is silent");
    }

    /// @dev A part is asked of the first venue only if its liquidity read answers: with it, the pull is the
    /// reported 40, and without it the pull is the whole 60 the payout needs
    function test_withdrawableNowCap_worksAtTheCapAndReadsSilentAbove() public {
        GasScriptedVenue first = _venue(HELD);
        _venue(HELD);
        first.setLiquidityCap(40e6);
        uint256 g0 = _entryGas(first, LIQUIDITY);

        first.script(LIQUIDITY, GasScriptedVenue.Mode.NeedsGas, g0);
        vm.expectCall(address(first), abi.encodeCall(first.withdrawExact, (40e6, address(metaVifi))), 1);
        metaVifi.fund(60e6);

        first.script(LIQUIDITY, GasScriptedVenue.Mode.NeedsGas, g0 + 1);
        vm.expectCall(address(first), abi.encodeCall(first.withdrawExact, (60e6, address(metaVifi))), 1);
        asset.burn(address(metaVifi), asset.balanceOf(address(metaVifi)));
        metaVifi.fund(60e6);
    }

    function test_withdrawExactCap_worksAtTheCapAndRefusesAbove() public {
        GasScriptedVenue v = _venue(HELD);
        uint256 g0 = _entryGas(v, WITHDRAW);

        v.script(WITHDRAW, GasScriptedVenue.Mode.NeedsGas, g0);
        metaVifi.fund(PAY);
        assertEq(asset.balanceOf(address(metaVifi)), PAY, "a pull at the cap pays");

        asset.burn(address(metaVifi), PAY);
        v.script(WITHDRAW, GasScriptedVenue.Mode.NeedsGas, g0 + 1);
        // The refusal carries the first four bytes of the venue's Error(string) revert
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__VenueCannotPay.selector, 0, PAY, hex"08c379a0"));
        metaVifi.fund(PAY);
    }

    /// @dev The full-pull fallback runs under the same write cap
    function test_fullPullFallbackCap_worksAtTheCapAndRefusesAbove() public {
        GasScriptedVenue v = _venue(HELD);
        uint256 g0 = _entryGas(v, WITHDRAW);

        v.script(WITHDRAW, GasScriptedVenue.Mode.FrictionOnPart, g0);
        metaVifi.fund(PAY);
        assertEq(asset.balanceOf(address(metaVifi)), HELD, "the fallback pulled the whole position");

        asset.burn(address(metaVifi), HELD);
        asset.mint(address(v), HELD);
        v.script(WITHDRAW, GasScriptedVenue.Mode.FrictionOnPart, g0 + 1);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__VenueCannotPay.selector, 0, PAY, hex"08c379a0"));
        metaVifi.fund(PAY);
    }

    /// @dev A withdrawal that spends as much as the heaviest measured cold withdrawal pays
    function test_withdrawExactCap_anHonestHeavyWithdrawalPays() public {
        GasScriptedVenue v = _venue(HELD);
        v.script(WITHDRAW, GasScriptedVenue.Mode.Spend, MEASURED_WRITE);
        metaVifi.fund(PAY);
        assertEq(asset.balanceOf(address(metaVifi)), PAY);
        // Spending the whole cap leaves nothing for the venue's own transfer, so it refuses
        asset.burn(address(metaVifi), PAY);
        v.script(WITHDRAW, GasScriptedVenue.Mode.Spend, TEST_WRITE_GAS);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__VenueCannotPay.selector, 0, PAY, hex""));
        metaVifi.fund(PAY);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Venues that burn their gas               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev One and two of two venues burn all their gas in each call the core makes. The mark, the
    /// status read and a payout all finish under the transaction gas cap
    function test_burners_everyCallIsSurvivedUnderTheTransactionGasCap() public {
        bytes4[5] memory selectors = [VALUATION, PRICE, LIQUIDITY, PRINCIPAL, WITHDRAW];
        for (uint256 s = 0; s < selectors.length; s++) {
            for (uint256 count = 1; count <= 2; count++) {
                uint256 snap = vm.snapshotState();
                _venues(2);
                _burn(selectors[s], count);
                // The mark reads a principal only for an empty venue that shows a loss
                if (selectors[s] == PRINCIPAL) {
                    for (uint256 i = 0; i < count; i++) {
                        venues[i].lose(HELD);
                    }
                }
                _assertSurvives(selectors[s], count);
                vm.revertToState(snap);
            }
        }
    }

    function _assertSurvives(bytes4 selector, uint256 count) internal {
        string memory label = string.concat("selector ", vm.toString(selector), " burners ", vm.toString(count));
        (bool ok,) = _call(address(metaVifi), abi.encodeCall(metaVifi.markYield, ()), TX_GAS);
        assertTrue(ok, string.concat("markYield completes: ", label));
        bool silent = selector == VALUATION || selector == PRICE;
        for (uint256 i = 0; i < 2; i++) {
            bool burning = i < count;
            assertEq(
                metaVifi.silentSince(address(venues[i])) != 0, silent && burning, string.concat("silence: ", label)
            );
        }
        (ok,) = _call(address(metaVifi), abi.encodeCall(metaVifi.aycStatus, ()), TX_GAS);
        assertTrue(ok, string.concat("aycStatus completes: ", label));
        (, address[] memory unreadable) = metaVifi.aycStatus();
        assertEq(unreadable.length, silent ? count : 0, string.concat("silent venues: ", label));
        bytes memory ret;
        (ok, ret) = _call(address(metaVifi), abi.encodeCall(metaVifi.fund, (PAY)), TX_GAS);
        assertTrue(ok || _isCannotPay(ok, ret), string.concat("fund completes or refuses by name: ", label));
    }

    /// @dev A burner costs the call about its cap and the rest of the call is unaffected
    function test_burners_aStatusReadCostsAtMostTheCaps() public {
        _venues(2);
        _burn(VALUATION, 2);
        metaVifi.aycStatus();
        // Each burner: a valuation to its cap and a principal read, which answers
        assertLt(vm.lastFrameGas().gasTotalUsed, 2 * TEST_READ_GAS + 200_000, "two burners cost two caps");
    }

    /// @dev A failing venue call in a Curator or Allocator door costs its cap, not the whole transaction
    function test_delistAdapter_aBurningPrincipalRevertsWithinItsCap() public {
        GasScriptedVenue v = _venue(0);
        v.script(PRINCIPAL, GasScriptedVenue.Mode.Burn, 0);
        (bool ok,) = _call(address(metaVifi), abi.encodeCall(metaVifi.delistAdapter, (address(v))), TX_GAS);
        assertFalse(ok, "the delisting fails as a whole");
        assertLt(vm.lastFrameGas().gasTotalUsed, 2 * TEST_READ_GAS, "and costs one cap");
    }

    function test_deployIdle_aBurningPrincipalRevertsWithinItsCap() public {
        GasScriptedVenue v = _venue(0);
        v.script(PRINCIPAL, GasScriptedVenue.Mode.Burn, 0);
        asset.mint(address(metaVifi), HELD);
        (bool ok,) = _call(address(metaVifi), abi.encodeCall(metaVifi.deployIdle, (address(v), HELD)), TX_GAS);
        assertFalse(ok, "the deposit fails as a whole");
        assertLt(vm.lastFrameGas().gasTotalUsed, 2 * TEST_READ_GAS, "and costs one cap");
    }

    /// @dev The valuation read that prices the deposit runs under the read cap as well: the venue answers
    /// every read before the deposit, takes it, and burns on the read after it
    function test_deployIdle_aBurningValuationAfterTheDepositRevertsWithinItsCap() public {
        GasScriptedVenue v = new GasScriptedVenue(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), HELD);
        metaVifi.listAdapter(
            address(v),
            DataTypes.AdmissionParams(HELD, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        bytes memory data = abi.encodeCall(metaVifi.deployIdle, (address(v), HELD));

        // Control: without the script the deposit goes through
        uint256 snap = vm.snapshotState();
        (bool ok,) = _call(address(metaVifi), data, TX_GAS);
        assertTrue(ok, "an honest venue takes the deposit");
        vm.revertToState(snap);

        v.script(IBaseAYCAdapter.deposit.selector, GasScriptedVenue.Mode.Burn, 0);
        (ok,) = _call(address(metaVifi), data, TX_GAS);
        assertFalse(ok, "the deposit fails as a whole");
        assertLt(vm.lastFrameGas().gasTotalUsed, 2 * TEST_READ_GAS, "and costs one cap");
    }

    function test_listAdapter_aBurningListingViewRevertsWithinItsCap() public {
        GasScriptedVenue v = new GasScriptedVenue(address(metaVifi), address(asset));
        v.script(IBaseAYCAdapter.isSynchronous.selector, GasScriptedVenue.Mode.Burn, 0);
        bytes memory data = abi.encodeCall(
            metaVifi.listAdapter,
            (
                address(v),
                DataTypes.AdmissionParams(0, 0, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
            )
        );
        (bool ok,) = _call(address(metaVifi), data, TX_GAS);
        assertFalse(ok, "the listing fails as a whole");
        assertLt(vm.lastFrameGas().gasTotalUsed, 2 * TEST_READ_GAS, "and costs one cap");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Huge revert payloads                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_fund_aHugeRevertPayloadCarriesFourBytes() public {
        GasScriptedVenue v = _venue(HELD);
        v.script(WITHDRAW, GasScriptedVenue.Mode.HugeRevert, 200_000);
        (bool ok, bytes memory ret) = _call(address(metaVifi), abi.encodeCall(metaVifi.fund, (PAY)), TX_GAS);
        assertFalse(ok);
        assertEq(ret, abi.encodeWithSelector(Errors.Core__VenueCannotPay.selector, 0, PAY, hex"deadbeef"));
        assertEq(ret.length, 164, "selector, idle, owed, offset, length and one word of reason");
    }

    function test_fuzz_fund_theReasonIsAtMostFourBytes(uint256 size) public {
        size = bound(size, 0, 50_000);
        GasScriptedVenue v = _venue(HELD);
        v.script(WITHDRAW, GasScriptedVenue.Mode.HugeRevert, size);
        (bool ok, bytes memory ret) = _call(address(metaVifi), abi.encodeCall(metaVifi.fund, (PAY)), TX_GAS);
        assertFalse(ok);
        uint256 kept = size < 4 ? size : 4;
        bytes memory reason = new bytes(kept);
        bytes memory marker = hex"deadbeef";
        for (uint256 i = 0; i < kept; i++) {
            reason[i] = marker[i];
        }
        assertEq(ret, abi.encodeWithSelector(Errors.Core__VenueCannotPay.selector, 0, PAY, reason));
    }

    /// @dev The caller pays for the payload it makes a venue build, never a second time to copy it
    function test_fund_aHugeRevertPayloadCostsTheCallerNoCopy() public {
        GasScriptedVenue v = _venue(HELD);
        v.script(WITHDRAW, GasScriptedVenue.Mode.Revert, 0);
        _call(address(metaVifi), abi.encodeCall(metaVifi.fund, (PAY)), TX_GAS);
        uint256 small = vm.lastFrameGas().gasTotalUsed;

        uint256 size = 200_000;
        v.script(WITHDRAW, GasScriptedVenue.Mode.HugeRevert, size);
        _call(address(metaVifi), abi.encodeCall(metaVifi.fund, (PAY)), TX_GAS);
        uint256 huge = vm.lastFrameGas().gasTotalUsed;

        // The venue pays memory expansion for the payload: 3 gas a word plus words squared over 512
        uint256 words = (size + 31) / 32;
        uint256 expansion = 3 * words + (words * words) / 512;
        assertLt(huge, small + expansion + 20_000, "the core copies none of it");
    }

    /// @dev A withdrawal that succeeds with less than one word of return data reverts the payout as a whole and
    /// undoes the venue's transfer, as decoding the return did. What the core should do about such a venue is a
    /// separate rule
    function test_fund_aSuccessWithLessThanAWordOfReturnDataRevertsAsAWhole() public {
        GasScriptedVenue v = _venue(HELD);
        v.script(WITHDRAW, GasScriptedVenue.Mode.ShortReturn, 0);
        (bool ok, bytes memory ret) = _call(address(metaVifi), abi.encodeCall(metaVifi.fund, (PAY)), TX_GAS);
        assertFalse(ok);
        assertEq(ret.length, 0, "an empty revert");
        // Reading a word that is not there would halt the frame and burn every unit of gas it holds
        assertLt(vm.lastFrameGas().gasTotalUsed, TX_GAS / 4, "the refusal is cheap");
        assertEq(asset.balanceOf(address(metaVifi)), 0, "the venue's transfer was undone");
    }

    /// @dev Return data longer than one word is read as its first word, as decoding it did
    function test_fund_aSuccessWithMoreThanAWordOfReturnDataIsRead() public {
        GasScriptedVenue v = _venue(HELD);
        v.script(WITHDRAW, GasScriptedVenue.Mode.LongReturn, 0);
        metaVifi.fund(PAY);
        assertEq(asset.balanceOf(address(metaVifi)), PAY);
        assertEq(metaVifi.aycMarked(address(v)), HELD - PAY, "the first word was settled as the consumed value");
    }

    /// @dev The friction error is the one refusal the core acts on, and four bytes are enough to match it
    function test_fund_theFallbackFiresOnTheFourByteSelector() public {
        GasScriptedVenue v = _venue(HELD);
        v.script(WITHDRAW, GasScriptedVenue.Mode.FrictionOnPart, 0);
        vm.expectCall(address(v), abi.encodeCall(v.withdrawExact, (PAY, address(metaVifi))), 1);
        vm.expectCall(address(v), abi.encodeCall(v.withdrawExact, (HELD, address(metaVifi))), 1);
        metaVifi.fund(PAY);
        assertEq(asset.balanceOf(address(metaVifi)), HELD);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         The floors                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The floor is one venue's capped calls times 64/63, the same for one, two or three venues
    function test_fund_theFloorIsTheFirstVenuesCapsTimes64Over63() public {
        for (uint256 n = 1; n <= 2; n++) {
            uint256 snap = vm.snapshotState();
            _venues(n);
            _assertFloor(abi.encodeCall(metaVifi.fund, (PAY)), _firstAskRequired());
            vm.revertToState(snap);
        }
    }

    function test_fund_theFloorsOfOneAskAndOneRetry() public pure {
        assertEq(_firstAskRequired(), 2_133_334, "2,100,000 times 64/63, rounded up");
        assertEq(_retryRequired(), 1_371_429, "1,350,000 times 64/63, rounded up");
    }

    /// @dev The floor is asked again before the next venue: after a first venue that spends most of its caps, the
    /// least gas the payout needs rises by what the first venue used, and the refusal still reports one venue's floor
    function test_fund_theNextVenuesFloorIsCheckedAfterTheFirstVenueUsedItsGas() public {
        _venues(2);
        bytes memory data = abi.encodeCall(metaVifi.fund, (HELD + PAY));
        uint256 honest = _assertFloor(data, _firstAskRequired());
        venues[0].script(VALUATION, GasScriptedVenue.Mode.Spend, TEST_READ_GAS - 15_000);
        venues[0].script(LIQUIDITY, GasScriptedVenue.Mode.Spend, TEST_READ_GAS - 15_000);
        venues[0].script(WITHDRAW, GasScriptedVenue.Mode.Spend, TEST_WRITE_GAS - 60_000);
        uint256 heavy = _assertFloor(data, _firstAskRequired());
        assertGt(heavy, honest + 1_000_000, "the second venue's floor is met after the first venue's gas is gone");
    }

    /// @dev Each venue is checked against its own caps: the first venue carries raised caps and the second the
    /// defaults, and a payout the first venue covers needs the first venue's floor, 3,657,143 gas, not the second's
    function test_fund_eachVenueIsCheckedAgainstItsOwnCaps() public {
        GasScriptedVenue raised = new GasScriptedVenue(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), HELD);
        metaVifi.listAdapter(
            address(raised),
            DataTypes.AdmissionParams(
                HELD, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, 2 * TEST_WRITE_GAS
            )
        );
        metaVifi.deployIdle(address(raised), HELD);
        venues.push(raised);
        _venue(HELD);
        uint256 raisedRequired = ((2 * TEST_READ_GAS + 2 * 2 * TEST_WRITE_GAS) * 64 + 62) / 63;
        assertEq(raisedRequired, 3_657_143);
        _assertFloor(abi.encodeCall(metaVifi.fund, (PAY)), raisedRequired);
    }

    function test_fund_belowTheFloorRevertsAsAWholeAndPaysNothing() public {
        _venues(2);
        uint256 required = _firstAskRequired();
        uint256 snap = vm.snapshotState();
        (bool ok, bytes memory ret) =
            _call(address(metaVifi), abi.encodeCall(metaVifi.fund, (PAY)), required - 1_000_000);
        assertTrue(_isFloorRevert(ok, ret), "refused below the floor");
        assertEq(asset.balanceOf(address(metaVifi)), 0, "nothing was pulled");
        vm.revertToState(snap);
        (ok, ret) = _call(address(metaVifi), abi.encodeCall(metaVifi.fund, (PAY)), required + required / 30 + 100_000);
        assertTrue(ok, "paid above it");
        assertEq(asset.balanceOf(address(metaVifi)), PAY);
    }

    /// @dev A refusal after an earlier venue paid undoes that payment: the revert is the whole call's. The first
    /// venue pays its 100e6 and the second venue's floor then refuses; nothing is left in the core
    function test_fund_aRefusalAtTheSecondVenueUndoesTheFirstVenuesPayment() public {
        _venues(2);
        venues[0].script(VALUATION, GasScriptedVenue.Mode.Spend, TEST_READ_GAS - 15_000);
        venues[0].script(LIQUIDITY, GasScriptedVenue.Mode.Spend, TEST_READ_GAS - 15_000);
        venues[0].script(WITHDRAW, GasScriptedVenue.Mode.Spend, TEST_WRITE_GAS - 60_000);
        bytes memory data = abi.encodeCall(metaVifi.fund, (HELD + PAY));
        // Enough for the first venue's floor and not for the second's after the first has used its gas
        uint256 gasLimit = _firstAskRequired() + 800_000;
        uint256 marked = metaVifi.aycMarked(address(venues[0]));
        (bool ok, bytes memory ret) = _call(address(metaVifi), data, gasLimit);
        assertTrue(_isFloorRevert(ok, ret), "the second venue's floor refuses");
        assertEq(asset.balanceOf(address(metaVifi)), 0, "the first venue's payment is undone");
        assertEq(metaVifi.aycMarked(address(venues[0])), marked, "and so is its watermark");
        assertEq(asset.balanceOf(address(venues[0])), HELD);
    }

    function test_fund_noFloorWhenIdleUsdcCoversThePayout() public {
        _venues(2);
        asset.mint(address(metaVifi), PAY);
        (bool ok,) = _call(address(metaVifi), abi.encodeCall(metaVifi.fund, (PAY)), 100_000);
        assertTrue(ok, "idle USDC covers it with no venue call, so no floor");
    }

    /// @dev For any venue count and any gas limit: below the floor the call is refused by the floor, at or
    /// above it the floor does not refuse
    function test_fuzz_fund_revertsBelowTheFloorAndOnlyThen(uint256 count, uint256 gasLimit) public {
        count = bound(count, 1, 2);
        gasLimit = bound(gasLimit, 400_000, TX_GAS);
        _venues(count);
        uint256 required = _firstAskRequired();
        (bool ok, bytes memory ret) = _call(address(metaVifi), abi.encodeCall(metaVifi.fund, (PAY)), gasLimit);
        if (_isFloorRevert(ok, ret)) {
            (uint256 available, uint256 reported) = _args(ret);
            assertEq(reported, required);
            assertLt(available, required);
            assertLt(gasLimit, required + required / 30 + 100_000, "refused only near or under the floor");
        } else {
            assertGe(gasLimit, required, "not refused only at or above the floor");
        }
    }

    function test_markYield_theFloorIsTheSumOfTheCapsTimes64Over63() public {
        uint256[2] memory counts = [uint256(1), 2];
        for (uint256 i = 0; i < counts.length; i++) {
            uint256 snap = vm.snapshotState();
            _venues(counts[i]);
            _assertFloor(abi.encodeCall(metaVifi.markYield, ()), _markRequired(counts[i]));
            vm.revertToState(snap);
        }
    }

    function test_lowerWatermarksForRaise_theFloorIsTheSumOfTheCapsTimes64Over63() public {
        _venues(2);
        _assertFloor(abi.encodeCall(metaVifi.lowerWatermarksForRaise, (1)), _raiseRequired(2));
    }

    /// @dev A write-down of nothing makes no venue read and has no floor
    function test_lowerWatermarksForRaise_noFloorWhenThereIsNothingToWriteDown() public {
        _venues(2);
        (bool ok,) = _call(address(metaVifi), abi.encodeCall(metaVifi.lowerWatermarksForRaise, (0)), 100_000);
        assertTrue(ok);
    }

    /// @dev Both passes of the write-down run under the floor. The first venue burns its price and principal reads
    /// in each pass, and the second needs nearly its whole cap on each of its two reads in each pass. At the least
    /// gas the floor admits the second venue is still read in the last pass, and carries the whole write-down. A floor
    /// of one pass of reads would leave it short there
    function test_lowerWatermarksForRaise_atTheFloorBothPassesReadAHeavyHonestVenueAfterBurners() public {
        _venues(2);
        venues[0].script(PRICE, GasScriptedVenue.Mode.Burn, 0);
        venues[0].script(PRINCIPAL, GasScriptedVenue.Mode.Burn, 0);
        venues[1].script(VALUATION, GasScriptedVenue.Mode.Spend, TEST_READ_GAS - 40_000);
        venues[1].script(PRICE, GasScriptedVenue.Mode.Spend, TEST_READ_GAS - 40_000);
        venues[1].lose(30e6);
        bytes memory data = abi.encodeCall(metaVifi.lowerWatermarksForRaise, (20e6));
        uint256 gStar = _assertFloor(data, _raiseRequired(2));
        (bool ok,) = _call(address(metaVifi), data, gStar);
        assertTrue(ok, "the write-down completes at the least gas the floor admits");
        assertEq(metaVifi.aycMarked(address(venues[1])), HELD - 20e6, "the heavy venue was read in both passes");
        assertEq(metaVifi.aycMarked(address(venues[0])), HELD, "the burner is silent and keeps its mark");
    }

    /// @dev Four venues at the caps of the lightest launch venue. The first three burn every read, so each burns its
    /// valuation and its principal in both passes of the write-down, and the last, which loses 30, carries the whole
    /// write-down of 20 because the others are silent. The two passes read every venue and still fit one transaction
    /// at 2^24 gas, and the least gas the floor admits is the floor of two passes
    function test_lowerWatermarksForRaise_threeBurningVenuesBesideOneFitOneTransaction() public {
        GasScriptedVenue[] memory four = _fourLaunchVenues();
        for (uint256 i = 0; i < 3; i++) {
            four[i].scriptReads(GasScriptedVenue.Mode.Burn, 0);
        }
        four[3].lose(30e6);
        bytes memory data = abi.encodeCall(metaVifi.lowerWatermarksForRaise, (20e6));
        _assertFloor(data, (4 * 6 * LAUNCH_SUSDS_READ * 64 + 62) / 63);

        uint256 before_ = gasleft();
        (bool ok,) = _call(address(metaVifi), data, TX_GAS);
        uint256 used = before_ - gasleft();
        assertTrue(ok, "three burning venues complete at the transaction gas cap");
        assertLt(used, TX_GAS, "inside one transaction");
        // Each burner burns two caps in each of the two passes: its valuation, then its principal
        assertGe(used, 3 * 2 * 2 * LAUNCH_SUSDS_READ, "both passes read every burner");
        assertEq(metaVifi.aycMarked(address(four[3])), HELD - 20e6, "the honest venue carries the write-down");
        for (uint256 i = 0; i < 3; i++) {
            assertEq(metaVifi.aycMarked(address(four[i])), HELD, "a silent venue keeps its mark");
        }
    }

    /// @dev The read of the impairment residual that a holder's claim and the rent write-down make has its own floor:
    /// one read of every venue, with one frame more between the check and the reads than the check's own
    function test_requireResidualGas_theFloorIsOneValueReadTimesTwoFrames() public {
        _venues(2);
        _assertFloor(abi.encodeCall(metaVifi.requireResidualGas, ()), _residualRequired(2));
    }

    /// @dev At the least gas the floor admits, after a venue that burns its price and principal reads, a venue that
    /// needs nearly its whole cap on both reads is still read at its value, not at its mark
    function test_residualRead_atTheFloorAHeavyHonestVenueAfterBurnersIsReadAtItsValue() public {
        _venues(2);
        venues[0].script(PRICE, GasScriptedVenue.Mode.Burn, 0);
        venues[0].script(PRINCIPAL, GasScriptedVenue.Mode.Burn, 0);
        venues[1].script(VALUATION, GasScriptedVenue.Mode.Spend, TEST_READ_GAS - 40_000);
        venues[1].script(PRICE, GasScriptedVenue.Mode.Spend, TEST_READ_GAS - 40_000);
        // A silent read of the heavy venue would count its mark, which is one unit
        metaVifi.setMarked(address(venues[1]), 1);
        bytes memory data = abi.encodeCall(metaVifi.residualRead, (2 * HELD));
        uint256 gStar = _assertFloor(data, _residualRequired(2));
        (bool ok, bytes memory ret) = _call(address(metaVifi), data, gStar);
        assertTrue(ok, "the read completes at the least gas the floor admits");
        (uint256 residual,) = abi.decode(ret, (uint256, uint256));
        assertEq(residual, 0, "the heavy venue counted at its value and the burner at its mark");
    }

    /// @dev Four burning venues at the launch caps: one read of the residual fits one transaction and uses at least
    /// the two burnt caps of each venue
    function test_residualRead_fourBurningVenuesAtTheLaunchCapsFitOneTransaction() public {
        GasScriptedVenue[] memory four = _fourLaunchVenues();
        for (uint256 i = 0; i < four.length; i++) {
            four[i].scriptReads(GasScriptedVenue.Mode.Burn, 0);
        }
        bytes memory data = abi.encodeCall(metaVifi.residualRead, (4 * HELD));
        uint256 before_ = gasleft();
        (bool ok,) = _call(address(metaVifi), data, TX_GAS);
        uint256 used = before_ - gasleft();
        assertTrue(ok, "four burning venues complete at the transaction gas cap");
        assertLt(used, TX_GAS);
        assertGe(used, 4 * 2 * LAUNCH_SUSDS_READ, "one read of every venue");
    }

    /// @dev Below the floor the read is refused before it makes a venue call
    function test_residualRead_belowTheFloorRevertsBeforeAnyVenueCall() public {
        _venues(2);
        (bool ok, bytes memory ret) =
            _call(address(metaVifi), abi.encodeCall(metaVifi.residualRead, (2 * HELD)), _residualRequired(2) - 200_000);
        assertTrue(_isFloorRevert(ok, ret));
    }

    /// @dev The compiled launch caps of the lightest launch venue, read 70,000 and withdrawal 260,000 (config.toml)
    uint256 internal constant LAUNCH_SUSDS_READ = 70_000;
    uint256 internal constant LAUNCH_SUSDS_WRITE = 260_000;

    function _fourLaunchVenues() internal returns (GasScriptedVenue[] memory four) {
        four = new GasScriptedVenue[](4);
        for (uint256 i = 0; i < four.length; i++) {
            four[i] = new GasScriptedVenue(address(metaVifi), address(asset));
            asset.mint(address(metaVifi), HELD);
            metaVifi.listAdapter(
                address(four[i]),
                DataTypes.AdmissionParams(
                    HELD, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, LAUNCH_SUSDS_READ, LAUNCH_SUSDS_WRITE
                )
            );
            venues.push(four[i]);
            metaVifi.deployIdle(address(four[i]), HELD);
        }
    }

    /// @dev Below the floor the mark reverts before it records any silence. Above it the same call records it
    function test_markYield_belowTheFloorRevertsAsAWholeAndWritesNothing() public {
        _venues(2);
        venues[0].script(VALUATION, GasScriptedVenue.Mode.Revert, 0);
        uint256 required = _markRequired(2);
        uint256 snap = vm.snapshotState();
        (bool ok, bytes memory ret) =
            _call(address(metaVifi), abi.encodeCall(metaVifi.markYield, ()), required - 500_000);
        assertTrue(_isFloorRevert(ok, ret));
        assertEq(metaVifi.silentSince(address(venues[0])), 0, "no silence recorded");
        vm.revertToState(snap);
        (ok,) = _call(address(metaVifi), abi.encodeCall(metaVifi.markYield, ()), required + required / 30 + 100_000);
        assertTrue(ok);
        assertEq(metaVifi.silentSince(address(venues[0])), block.timestamp, "silence recorded above the floor");
    }

    /// @dev At the least gas the floor admits, after a burner, a venue that needs half its cap is still read
    function test_markYield_atTheFloorAHeavyHonestVenueAfterBurnersStaysTrusted() public {
        _venues(2);
        venues[0].script(VALUATION, GasScriptedVenue.Mode.Burn, 0);
        venues[1].script(VALUATION, GasScriptedVenue.Mode.Spend, TEST_READ_GAS / 2 - 10_000);
        venues[1].script(PRICE, GasScriptedVenue.Mode.Spend, TEST_READ_GAS / 2 - 10_000);
        bytes memory data = abi.encodeCall(metaVifi.markYield, ());
        uint256 gStar = _assertFloor(data, _markRequired(2));
        (bool ok,) = _call(address(metaVifi), data, gStar);
        assertTrue(ok, "the mark completes at the least gas the floor admits");
        assertEq(metaVifi.silentSince(address(venues[1])), 0, "the heavy honest venue was read");
        assertGt(metaVifi.silentSince(address(venues[0])), 0);
    }

    /// @dev Views have no floor: a status read at little gas answers
    function test_views_haveNoFloor() public {
        _venues(2);
        (bool ok, bytes memory ret) = _call(address(metaVifi), abi.encodeCall(metaVifi.aycStatus, ()), 400_000);
        assertTrue(ok, "aycStatus answers at 400,000 gas");
        assertFalse(_isFloorRevert(ok, ret));
        (ok,) = _call(address(metaVifi), abi.encodeCall(metaVifi.aycValue, ()), 400_000);
        assertTrue(ok);
    }
}
