// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Per-(key, target) signed deltas in transient storage (spec 6.4).
/// v4's `CurrencyDelta` with the currency-side 160-bit mask dropped: a ViFi key
/// is a full 256-bit id, so keeping the mask would alias two ids sharing their
/// low 160 bits and let one currency's delta clobber another's.
/// @dev One library for the core, the router (#31), and the lens (#38), so all
/// three address the same slot by construction.
library CurrencyDelta {
    /// @dev Spec 6.4, verbatim: the encoding left-pads the target, which is
    /// v4's surviving target-side mask, and appends the key untouched.
    function _computeSlot(address target, bytes32 key) internal pure returns (bytes32 slot) {
        slot = keccak256(abi.encode(target, key));
    }

    function getDelta(bytes32 key, address target) internal view returns (int256 delta) {
        bytes32 slot = _computeSlot(target, key);
        assembly ("memory-safe") {
            delta := tload(slot)
        }
    }

    /// @dev An `int256` accumulator over an `int128` value (spec 6.4, "Delta width").
    /// @return previous The prior value.
    /// @return newValue The modified result.
    function applyDelta(bytes32 key, address target, int128 delta) internal returns (int256 previous, int256 newValue) {
        bytes32 slot = _computeSlot(target, key);
        assembly ("memory-safe") {
            previous := tload(slot)
        }
        newValue = previous + delta;
        assembly ("memory-safe") {
            tstore(slot, newValue)
        }
    }
}
