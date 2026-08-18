// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Vm} from "@forge-std/Vm.sol";

/// @notice Raw-storage snapshots for operations whose conservation rows are zero.
/// @dev Derives the ERC-7201 root and VFE mapping slot locally on purpose: this
/// helper is independent evidence and must never import `CoreSlots`.
library CoreStateDiff {
    // Covers the adapter registry at root+9. The former 9-slot sweep stopped at
    // roles.guardian, so an operation that wrote the registry read as "no
    // singleton write".
    uint256 internal constant SINGLETON_SLOTS = 10;
    // Covers both tail fields, xSynF and the appended params. The former
    // 29-slot sweep stopped at thetaBreachedAt and could miss either.
    uint256 internal constant VFE_SLOTS = 33;

    struct Snapshot {
        bytes32[SINGLETON_SLOTS] singleton;
        bytes32[VFE_SLOTS] vfe;
    }

    function snapshot(Vm vm, address core, bytes32 ccy) internal view returns (Snapshot memory result) {
        uint256 root =
            uint256(keccak256(abi.encode(uint256(keccak256("vifi.core.main")) - 1)) & ~bytes32(uint256(0xff)));
        for (uint256 i = 0; i < SINGLETON_SLOTS; i++) {
            result.singleton[i] = vm.load(core, bytes32(root + i));
        }

        uint256 vfeBase = uint256(keccak256(abi.encode(ccy, root + 2)));
        for (uint256 i = 0; i < VFE_SLOTS; i++) {
            result.vfe[i] = vm.load(core, bytes32(vfeBase + i));
        }
    }

    /// @notice Returns true iff P3 changed only oR and its acceptance-time slot.
    function onlyOracleFieldsChanged(Snapshot memory before_, Snapshot memory after_) internal pure returns (bool) {
        for (uint256 i = 0; i < SINGLETON_SLOTS; i++) {
            if (before_.singleton[i] != after_.singleton[i]) return false;
        }
        for (uint256 i = 0; i < VFE_SLOTS; i++) {
            if (i != 14 && i != 15 && before_.vfe[i] != after_.vfe[i]) return false;
        }
        return true;
    }

    /// @notice Returns true iff P5 changed only S_U and H_U.
    function onlyVentFieldsChanged(Snapshot memory before_, Snapshot memory after_) internal pure returns (bool) {
        for (uint256 i = 0; i < SINGLETON_SLOTS; i++) {
            if (before_.singleton[i] != after_.singleton[i]) return false;
        }
        for (uint256 i = 0; i < VFE_SLOTS; i++) {
            if (i != 0 && i != 12 && before_.vfe[i] != after_.vfe[i]) return false;
        }
        return true;
    }

    function identical(Snapshot memory before_, Snapshot memory after_) internal pure returns (bool) {
        for (uint256 i = 0; i < SINGLETON_SLOTS; i++) {
            if (before_.singleton[i] != after_.singleton[i]) return false;
        }
        for (uint256 i = 0; i < VFE_SLOTS; i++) {
            if (before_.vfe[i] != after_.vfe[i]) return false;
        }
        return true;
    }
}
