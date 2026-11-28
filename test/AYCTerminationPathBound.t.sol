// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {AYC_READ_GAS_MIN, IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {AYC_KEEP_EXPOSURE_CAP, AYC_KEEP_GAS_CAP} from "src/interfaces/core/IAYCRegistry.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {Errors} from "src/utils/Errors.sol";
import {GasRelay} from "test/AYCGasRelayFrames.t.sol";
import {GasVenueFixture} from "test/AYCGasBurningVenues.t.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";

/// @notice The termination doors and the mark at the transaction's gas cap, through the three relay frames a smart
/// account may add, with the largest venue set the bound admits at the default caps (two venues) and also with one
/// venue raised to the largest read cap it admits, every venue spending its full caps in every read. Needs no RPC
contract AYCTerminationPathBoundTest is GasVenueFixture {
    uint256 internal constant TX_EXTRA = 21_000 + 400 * 16;
    // The largest read cap one of two venues can have beside a default one
    uint256 internal constant LARGEST_RAISE = 685_813;

    function _newVenue() internal override returns (address) {
        return address(new GasScriptedVenue(address(meta), Addresses.USDC));
    }

    function _burn(bytes4, uint256) internal override {}

    /// @dev Valuation answers after almost its cap, price time burns its cap and fails, principal spends almost its
    /// cap: three capped calls each time the venue is read
    function _fullCaps() internal {
        for (uint256 i = 0; i < venues.length; i++) {
            uint256 cap = meta.admissionParams(venues[i]).readGas;
            GasScriptedVenue v = GasScriptedVenue(venues[i]);
            v.script(IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Spend, cap - 20_000);
            v.script(IBaseAYCAdapter.priceUpdatedAt.selector, GasScriptedVenue.Mode.Burn, 0);
            v.script(IBaseAYCAdapter.principal.selector, GasScriptedVenue.Mode.Spend, cap - 20_000);
        }
    }

    function _via(address target, bytes memory data, uint256 frames, uint256 g) internal returns (bool ok) {
        uint256 snap = vm.snapshotState();
        for (uint256 i = 0; i < frames; i++) {
            GasRelay r = new GasRelay();
            data = abi.encodeCall(GasRelay.exec, (target, data));
            target = address(r);
        }
        (ok,) = target.call{gas: g}(data);
        ok = ok && meta.currency(id).terminated;
        vm.revertToState(snap);
    }

    function _markVia(uint256 frames, uint256 g) internal returns (bool ok) {
        uint256 snap = vm.snapshotState();
        address target = address(keeper);
        bytes memory data = abi.encodeCall(keeper.markYield, ());
        for (uint256 i = 0; i < frames; i++) {
            GasRelay r = new GasRelay();
            data = abi.encodeCall(GasRelay.exec, (target, data));
            target = address(r);
        }
        (ok,) = target.call{gas: g}(data);
        vm.revertToState(snap);
    }

    function _assertDoorsFit() internal {
        uint256 g = TX_GAS - TX_EXTRA;
        assertTrue(_markVia(3, g), "markYield through three frames");
        assertTrue(_via(address(keeper), abi.encodeCall(keeper.enforceTermination, (id)), 3, g), "enforceTermination");
        meta.cosignTermination(id);
        assertTrue(_via(address(keeper), abi.encodeCall(keeper.declareTermination, (id)), 0, g), "declareTermination");
    }

    function test_doors_fitTheTransactionGasCapThroughThreeRelayFramesAtFullCaps() public {
        _fullCaps();
        _assertDoorsFit();
    }

    function test_doors_fitAfterOneVenueIsRaisedToTheLargestAdmittedCap() public {
        meta.stepAdapterCap(venues[0], AYC_KEEP_EXPOSURE_CAP, LARGEST_RAISE, AYC_KEEP_GAS_CAP);
        _fullCaps();
        _assertDoorsFit();
    }
}
