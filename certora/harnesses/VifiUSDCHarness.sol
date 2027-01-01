// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { VifiUSDC } from "src/vault/VifiUSDC.sol";
import { TransientSlot } from "@openzeppelin/contracts/utils/TransientSlot.sol";

// Reads the claim and queue views the vault keeps internal, each a call through to the real function over real
// storage; adds no storage and overrides nothing. Every getter is total, so a rule over any epoch or index stays
// non vacuous.
contract VifiUSDCHarness is VifiUSDC {
    using TransientSlot for bytes32;
    using TransientSlot for TransientSlot.Uint256Slot;

    // A proxy runs `initialize` once, but the logic's own constructor closes it, so the harness writes here what
    // `initialize` writes, its timing check included. Keep it the same as `VifiUSDC.initialize`.
    constructor(address _metaVifi, address _usdc, address _governance, uint64 _cooldown, uint64 _epochLength)
        VifiUSDC(_metaVifi, _usdc, _governance)
    {
        _checkEpochTiming(_cooldown, _epochLength);
        cooldown = _cooldown;
        epochLength = _epochLength;
        epochIndex = 1;
        settlementEpoch = 1;
        epochs[1].cutoffTime = uint64(block.timestamp) + _epochLength;
        epochs[1].eligibleTime = epochs[1].cutoffTime + _cooldown;
        lastFeeAccrual = uint64(block.timestamp);
    }

    // The claim rules compare what a controller may take from an epoch with what redeem and withdraw pay.
    function claimableExt(uint64 epoch, address controller) external view returns (uint256) {
        return _claimable(epoch, controller);
    }

    // The epoch's share to USDC conversion; zero for an epoch without requested shares, which the source never
    // converts.
    function settlementAssetsExt(uint64 epoch, uint256 shares) external view returns (uint256) {
        if (epochs[epoch].sharesRequested == 0) return 0;
        return _settlementAssets(epoch, shares);
    }

    // The head of a controller's queue as redeem and withdraw find it, without moving the cursor.
    function peekHeadExt(address controller) external view returns (uint64 epoch, bool found) {
        return _peekHead(controller);
    }

    // The queue rules bound and walk a controller's epoch list.
    function controllerEpochsLength(address controller) external view returns (uint256) {
        return controllerEpochs[controller].length;
    }

    // Zero past the end of the list.
    function controllerEpochAt(address controller, uint256 index) external view returns (uint64) {
        if (index >= controllerEpochs[controller].length) return 0;
        return controllerEpochs[controller][index];
    }

    // The core the vault was built over, the address every custodian door and core view is called on.
    function metaVifiExt() external view returns (address) {
        return i_metaVifi;
    }

    // The governance the two setters ask, which the governance pins name.
    function governanceExt() external view returns (address) {
        return i_governance;
    }

    // The USDC the vault pulls on a deposit and pays on a claim, the token every USDC leg of the source names.
    function usdcExt() external view returns (address) {
        return i_usdc;
    }

    // Whether a nonReentrant function of the vault is on the stack, as the guard itself reads it.
    function entered() external view returns (bool) {
        return _reentrancyGuardEntered();
    }

    // The whole word of the guard's transient slot, read without the boolean view, so a word other than 0 or 1
    // reads as it is and the read never reverts.
    function reentrancyGuardWord() external view returns (uint256) {
        return _reentrancyGuardStorageSlot().asUint256().tload();
    }
}
