// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Transient set of the currencies a lock session mutated: the close
/// checkpoint iterates it and the identity suite (#33) asserts over each
/// (spec 5.1). First-party flash machinery beside the inherited v4 trio.
/// @dev Transient storage stays fixed-slot by discipline (spec 6.5): hand
/// picked keccak-derived slots in the v4 Lock idiom, never ERC-7201. `add`
/// dedupes via a per-currency transient flag; `clear` runs per session, not
/// per transaction, because direct-door sessions can share one tx.
library TouchedCurrencies {
    // keccak256("vifi.transient.touched.count") - 1
    bytes32 internal constant COUNT_SLOT = 0xe4d26e36267a28f72e1163f696047b7d69ee04a81b29da30998cf70bf86e51c6;
    // keccak256("vifi.transient.touched.element") - 1; element i at base + i
    bytes32 internal constant ELEMENT_BASE = 0x9247e623e739f8355dcf1af986431baed3daecac852d909ad0b95a0f29e0fa7c;
    // keccak256("vifi.transient.touched.flag") - 1; per-currency flag at
    // keccak256(ccy, FLAG_SALT)
    bytes32 internal constant FLAG_SALT = 0x6ff5ec3c8ada4b9ac3bc58bef28913c3c51967426c2531fe7b98d099047587d0;

    function _flagSlot(bytes32 ccy) private pure returns (bytes32 slot) {
        assembly ("memory-safe") {
            mstore(0x00, ccy)
            mstore(0x20, FLAG_SALT)
            slot := keccak256(0x00, 0x40)
        }
    }

    function add(bytes32 ccy) internal {
        bytes32 flag = _flagSlot(ccy);
        assembly ("memory-safe") {
            if iszero(tload(flag)) {
                tstore(flag, 1)
                let n := tload(COUNT_SLOT)
                tstore(add(ELEMENT_BASE, n), ccy)
                tstore(COUNT_SLOT, add(n, 1))
            }
        }
    }

    function count() internal view returns (uint256 n) {
        assembly ("memory-safe") {
            n := tload(COUNT_SLOT)
        }
    }

    function at(uint256 i) internal view returns (bytes32 ccy) {
        assembly ("memory-safe") {
            ccy := tload(add(ELEMENT_BASE, i))
        }
    }

    function clear() internal {
        uint256 n = count();
        for (uint256 i = 0; i < n; i++) {
            bytes32 flag = _flagSlot(at(i));
            assembly ("memory-safe") {
                tstore(flag, 0)
                tstore(add(ELEMENT_BASE, i), 0)
            }
        }
        assembly ("memory-safe") {
            tstore(COUNT_SLOT, 0)
        }
    }
}
