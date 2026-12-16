// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AYC_KEEP_EXPOSURE_CAP} from "src/interfaces/core/IAYCRegistry.sol";
import {AycLib} from "src/lib/AycLib.sol";
import {WaterfallLib} from "src/lib/WaterfallLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

contract AycLibHarness {
    DataTypes.AycRegistry internal registry;
    mapping(address => uint256) public aycMarked;
    // No currency is registered, so the mark books no gain and no loss and only reads and records the venues.
    mapping(bytes32 => DataTypes.Currency) internal currencies;
    bytes32[] internal currencyIds;
    IERC20 internal immutable i_usdc;

    /// @dev The idle USDC floor the harness hands the library; zero until a test sets it.
    uint256 public bufferFloor;

    /// @dev The library does not check the compiled ramp ranges; the core's constructor does.
    constructor(IERC20 _usdc, DataTypes.RampParams memory _ramp) {
        i_usdc = _usdc;
        registry.ramp = _ramp;
    }

    function listAdapter(address venue, DataTypes.AdmissionParams calldata params) external {
        AycLib.listAdapter(registry, aycMarked, venue, params, 7 days);
    }

    function stepAdapterCap(address venue, uint256 newCap, uint256 readGas, uint256 writeGas) external {
        AycLib.stepAdapterCap(registry, aycMarked, venue, newCap, readGas, writeGas);
    }

    /// @dev The listing and step doors read the core's USDC through this getter, as on `MetaVifi`.
    function usdc() external view returns (IERC20) {
        return i_usdc;
    }

    function capRaisedAt(address venue) external view returns (uint256) {
        return registry.capRaisedAt[venue];
    }

    function delistAdapter(address venue) external {
        AycLib.delistAdapter(registry, aycMarked, venue);
    }

    function recoverRetiredVenue(address venue) external returns (uint256) {
        return AycLib.redeemRetired(venue);
    }

    /// @dev A gas-only step: the exposure cap and the ramp stay as they are.
    function raiseAdapterGasCaps(address venue, uint256 readGas, uint256 writeGas) external {
        AycLib.stepAdapterCap(registry, aycMarked, venue, AYC_KEEP_EXPOSURE_CAP, readGas, writeGas);
    }

    function setBufferFloor(uint256 floor) external {
        bufferFloor = floor;
    }

    /// @dev Test-only: isolates the watermark from the venue's own principal and value.
    function setMarked(address venue, uint256 value) external {
        aycMarked[venue] = value;
    }

    function deployIdle(address venue, uint256 amount) external returns (uint256) {
        return AycLib.deployIdle(registry, aycMarked, i_usdc, venue, amount, bufferFloor);
    }

    function fund(uint256 amount) external returns (uint256) {
        return AycLib.fund(registry, aycMarked, i_usdc, amount);
    }

    function markYield() external returns (uint256 y, uint256 newAU, uint256 shortfall) {
        (y, newAU, shortfall,) = WaterfallLib.markYield(currencies, currencyIds, aycMarked, 0, 0, i_usdc, registry);
    }

    function silentSince(address venue) external view returns (uint256) {
        return registry.silentSince[venue];
    }

    function pendingGain() external view returns (uint256) {
        return registry.pendingGain;
    }

    function lowerWatermarksForRaise(uint256 realized) external {
        AycLib.lowerWatermarksForRaise(registry, aycMarked, realized);
    }

    function requireResidualGas() external view {
        AycLib.requireResidualGas(registry);
    }

    /// @dev The shape of TerminationLib's read of the impairment residual: the floor check, then the read through
    /// WaterfallLib and AycLib. aU is the float the books answer for, so a venue read as silent shows as a loss
    function residualRead(uint256 aU) external view returns (uint256 residual, uint256 vaultClaim) {
        AycLib.requireResidualGas(registry);
        return WaterfallLib.impairmentResidual(currencies, currencyIds, aU, 0, i_usdc, registry, aycMarked);
    }

    function admissionParams(address venue) external view returns (DataTypes.AdmissionParams memory) {
        return registry.params[venue];
    }

    function gainCeilingBps(address venue) external view returns (uint256) {
        return registry.params[venue].maxGainBps;
    }

    function adapters(uint256 index) external view returns (address) {
        return registry.venues[index];
    }

    function adapterCount() external view returns (uint256) {
        return registry.venues.length;
    }

    function aycValue() external view returns (uint256) {
        return AycLib.value(registry, aycMarked);
    }

    function frozenHeld() external view returns (uint256 held) {
        (,, held) = AycLib.status(registry, aycMarked);
    }

    function aycStatus() external view returns (uint256 total, address[] memory unreadable) {
        (total, unreadable,) = AycLib.status(registry, aycMarked);
    }

    function snapshot() external view returns (uint256 total, uint256[] memory values, bool[] memory readable) {
        (total, values, readable,) = AycLib.snapshot(registry, aycMarked);
    }
}
