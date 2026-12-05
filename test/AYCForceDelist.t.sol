// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {MAX_CURATOR_DELAY} from "src/interfaces/core/IAYCRegistry.sol";
import {TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";
import {SilentVenueWriteDownBase, IKeeperWriteDown} from "test/SilentVenueWriteDown.t.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The forced delist's door, written as an interface so that the suite compiles against the code before it
interface IForceDelistDoor {
    function forceDelistAdapter(address venue) external;
    function writtenOff(address venue) external view returns (uint256);
    function listAdapter(address venue, DataTypes.AdmissionParams calldata params) external;
}

/// @notice The forced delist through the real core: it removes a venue that has stopped answering without a call to
/// it, whether the venue reverts in every call, burns its gas or has no code, and it is gated on storage alone
contract AYCForceDelistTest is SilentVenueWriteDownBase {
    event AdapterDelisted(address indexed adapter);
    event AdapterForceDelisted(address indexed adapter, uint256 writtenOff);

    uint256 internal constant DEPOSIT = 20_000e6;
    bytes4 internal constant WATERMARK_NOT_ZERO = bytes4(keccak256("AYC__WatermarkNotZero(address,uint256)"));
    bytes4 internal constant FREEZE_NOT_OVER_ERR = bytes4(keccak256("AYC__FreezeNotOver(address,uint256)"));
    bytes4 internal constant SILENCE_NOT_MARKED = bytes4(keccak256("AYC__SilenceNotMarked(address)"));
    bytes4 internal constant NOT_AUTHORIZED = bytes4(keccak256("NotAuthorized(address,bytes4)"));
    bytes4 internal constant NOT_LISTED = bytes4(keccak256("AYC__NotListed(address)"));
    bytes4 internal constant VENUE_RETIRED = bytes4(keccak256("AYC__VenueRetired(address)"));

    IForceDelistDoor internal door;

    function _setUpVenue() internal {
        door = IForceDelistDoor(address(meta));
        _fillFloat(GENESIS_FLOAT);
        idA = _createCurrency("NGN", PROVISION);
        meta.deployIdle(address(venue), DEPOSIT);
    }

    function _revertEveryCall() internal {
        venue.scriptReads(GasScriptedVenue.Mode.Revert, 0);
    }

    function _burnEveryCall() internal {
        venue.scriptReads(GasScriptedVenue.Mode.Burn, 0);
    }

    /// @dev One mark stamps the silence, and the window passes
    function _stampAndWait() internal {
        keeper.markYield();
        silentStart = vm.getBlockTimestamp();
        vm.warp(silentStart + MAX_CURATOR_DELAY);
    }

    function _writeDownToZero() internal {
        IKeeperWriteDown(address(keeper)).writeDown(address(venue), 0, EVIDENCE);
    }

    function _forceDelistAtTheGasCap() internal returns (bool ok, uint256 used) {
        uint256 before = gasleft();
        (ok,) = address(meta).call{gas: TX_GAS - TX_EXTRA}(
            abi.encodeCall(IForceDelistDoor.forceDelistAdapter, (address(venue)))
        );
        used = before - gasleft();
    }

    function _assertRemoved(uint256 expectedWrittenOff) internal view {
        assertEq(meta.adapterCount(), 0, "the venue left the registry");
        assertEq(meta.aycMarked(address(venue)), 0, "no watermark");
        assertFalse(meta.admissionParams(address(venue)).exposureCap != 0, "its row is cleared");
        assertEq(IKeeperWriteDown(address(meta)).writtenDown(address(venue)), 0, "no written-down amount");
        assertEq(door.writtenOff(address(venue)), expectedWrittenOff, "the written-off amount is stored");
    }

    function _assertRelistRefused() internal {
        vm.expectRevert(abi.encodeWithSelector(VENUE_RETIRED, address(venue)));
        door.listAdapter(
            address(venue),
            DataTypes.AdmissionParams(DEPOSIT, 2_000, 21 days, MAX_CURATOR_DELAY, TEST_READ_GAS, TEST_WRITE_GAS)
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              A venue that never answers leaves             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_forceDelist_removesAVenueThatRevertsInEveryCall() public {
        _setUpVenue();
        _revertEveryCall();
        _stampAndWait();
        _writeDownToZero();
        uint256 owed = IKeeperWriteDown(address(meta)).writtenDown(address(venue));
        assertGt(owed, 0, "fixture: a write-down is outstanding");

        // A count of zero matches every call to the venue.
        vm.expectCall(address(venue), "", 0);
        vm.expectEmit(true, false, false, true, address(meta));
        emit AdapterForceDelisted(address(venue), owed);
        (bool ok, uint256 used) = _forceDelistAtTheGasCap();
        emit log_named_uint("gas of a forced delist of a venue that reverts in every call", used);

        assertTrue(ok);
        _assertRemoved(owed);
        _assertRelistRefused();
    }

    function test_forceDelist_removesAVenueThatBurnsItsGasUnderTheTransactionCap() public {
        _setUpVenue();
        _burnEveryCall();
        _stampAndWait();
        _writeDownToZero();
        uint256 owed = IKeeperWriteDown(address(meta)).writtenDown(address(venue));

        vm.expectCall(address(venue), "", 0);
        (bool ok, uint256 used) = _forceDelistAtTheGasCap();
        emit log_named_uint("gas of a forced delist of a venue that burns its gas", used);

        assertTrue(ok, "it fits 2^24 gas");
        assertLt(used, TEST_READ_GAS, "and spends none of the venue's caps");
        _assertRemoved(owed);
        _assertRelistRefused();
    }

    function test_forceDelist_removesAListedVenueWithNoCode() public {
        _setUpVenue();
        vm.etch(address(venue), "");
        _stampAndWait();
        _writeDownToZero();
        uint256 owed = IKeeperWriteDown(address(meta)).writtenDown(address(venue));
        assertGt(owed, 0, "fixture: a write-down is outstanding");

        (bool ok,) = _forceDelistAtTheGasCap();

        assertTrue(ok);
        _assertRemoved(owed);
        _assertRelistRefused();
    }

    /// @dev Another venue stays listed and keeps its place and its watermark
    function test_forceDelist_keepsTheOtherVenuesInTheirOrder() public {
        _setUpVenue();
        GasScriptedVenue other = new GasScriptedVenue(address(meta), Addresses.USDC);
        meta.listAdapter(
            address(other),
            DataTypes.AdmissionParams(5_000e6, 2_000, 21 days, MAX_CURATOR_DELAY, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        meta.deployIdle(address(other), 1_000e6);
        uint256 otherMarked = meta.aycMarked(address(other));
        _revertEveryCall();
        _stampAndWait();
        _writeDownToZero();

        (bool ok,) = _forceDelistAtTheGasCap();

        assertTrue(ok);
        assertEq(meta.adapterCount(), 1);
        assertEq(meta.adapters(0), address(other));
        assertEq(meta.aycMarked(address(other)), otherMarked);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*               What it is gated on, and no more             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_forceDelist_revertsForAVenueThatIsNotListed() public {
        _setUpVenue();
        vm.expectRevert(abi.encodeWithSelector(NOT_LISTED, address(0xBEEF)));
        door.forceDelistAdapter(address(0xBEEF));
    }

    /// @dev A healthy venue has no silence stamped, so the forced delist cannot skip the sweep the ordinary delist asks
    function test_forceDelist_revertsForAVenueThatNeverWentSilent() public {
        _setUpVenue();
        keeper.markYield();
        vm.expectRevert(abi.encodeWithSelector(SILENCE_NOT_MARKED, address(venue)));
        door.forceDelistAdapter(address(venue));
    }

    function test_forceDelist_revertsBeforeTheFreezeWindowEndsAndRunsAtItsLastSecond() public {
        _setUpVenue();
        _revertEveryCall();
        keeper.markYield();
        uint256 start = vm.getBlockTimestamp();
        // The watermark is above zero too, so write down first at the window's end, then check the boundary on a
        // second venue state: the window check comes before the watermark check.
        vm.warp(start + MAX_CURATOR_DELAY - 1);
        vm.expectRevert(abi.encodeWithSelector(FREEZE_NOT_OVER_ERR, address(venue), start + MAX_CURATOR_DELAY));
        door.forceDelistAdapter(address(venue));

        vm.warp(start + MAX_CURATOR_DELAY);
        _writeDownToZero();
        door.forceDelistAdapter(address(venue));
        assertEq(meta.adapterCount(), 0);
    }

    function test_forceDelist_revertsWhileTheWatermarkIsAboveZero() public {
        _setUpVenue();
        _revertEveryCall();
        _stampAndWait();
        uint256 watermark = meta.aycMarked(address(venue));
        assertGt(watermark, 0);

        vm.expectRevert(abi.encodeWithSelector(WATERMARK_NOT_ZERO, address(venue), watermark));
        door.forceDelistAdapter(address(venue));

        // One unit above zero is still above zero.
        IKeeperWriteDown(address(keeper)).writeDown(address(venue), 1, EVIDENCE);
        vm.expectRevert(abi.encodeWithSelector(WATERMARK_NOT_ZERO, address(venue), 1));
        door.forceDelistAdapter(address(venue));

        _writeDownToZero();
        door.forceDelistAdapter(address(venue));
        assertEq(meta.adapterCount(), 0);
    }

    function test_forceDelist_isCuratorOnly() public {
        _setUpVenue();
        _revertEveryCall();
        _stampAndWait();
        _writeDownToZero();

        address stranger = makeAddr("stranger");
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(NOT_AUTHORIZED, stranger, IForceDelistDoor.forceDelistAdapter.selector));
        door.forceDelistAdapter(address(venue));
        assertEq(meta.adapterCount(), 1);
    }

    /// @dev A venue that recovered and was marked trusted again is no longer silent, so it cannot be force-delisted
    function test_forceDelist_revertsOnceTheVenueAnswersAgainAndAMarkSeesIt() public {
        _setUpVenue();
        _revertEveryCall();
        _stampAndWait();
        _writeDownToZero();
        venue.scriptReads(GasScriptedVenue.Mode.Honest, 0);
        keeper.markYield();

        vm.expectRevert(abi.encodeWithSelector(SILENCE_NOT_MARKED, address(venue)));
        door.forceDelistAdapter(address(venue));
    }
}
