// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Test venue that forwards every call to an adapter implementation and, for a chosen selector,
/// answers a successful call with fewer bytes than the one word the ABI promises. It stands for a venue
/// behind a forwarding contract whose answer for one function is not the adapter's.
contract ShortReturnVenue {
    address internal immutable i_implementation;

    constructor(address _implementation) {
        i_implementation = _implementation;
    }

    /// @dev length is the number of bytes a successful call to selector returns. on false restores the
    /// implementation's own answer. The setting sits at a hashed slot, clear of the adapter's storage.
    function setShort(bytes4 selector, uint256 length, bool on) external {
        bytes32 slot = _slot(selector);
        uint256 stored = on ? length + 1 : 0;
        assembly ("memory-safe") {
            sstore(slot, stored)
        }
    }

    fallback() external {
        address implementation = i_implementation;
        bytes32 slot = _slot(msg.sig);
        assembly {
            calldatacopy(0, 0, calldatasize())
            let ok := delegatecall(gas(), implementation, 0, calldatasize(), 0, 0)
            returndatacopy(0, 0, returndatasize())
            if iszero(ok) { revert(0, returndatasize()) }
            let stored := sload(slot)
            if stored { return(0, sub(stored, 1)) }
            return(0, returndatasize())
        }
    }

    function _slot(bytes4 selector) internal pure returns (bytes32) {
        return keccak256(abi.encode("ShortReturnVenue.short", selector));
    }
}
