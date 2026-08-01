// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {SafeCallback} from "src/base/SafeCallback.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Simulate-and-revert machinery for ViFi router quotes.
/// @dev Descends from v4-periphery's `base/BaseV4Quoter.sol`. ViFi simulates
/// through its core plan door and carries amount plus measured callback gas in
/// one error.
abstract contract BaseViFiQuoter is SafeCallback {
    /// @dev Restricts quote internals to external self-calls from this router.
    modifier selfOnly() {
        _onlySelf();
        _;
    }

    /// @dev Rejects direct calls to self-only quote internals.
    function _onlySelf() internal view {
        require(msg.sender == address(this), Errors.VFR__NotSelf());
    }

    /// @dev Routes a recognized quote callback into simulate-and-revert execution.
    function _unlockCallback(bytes calldata data) internal virtual override returns (bytes memory) {
        return _quoteUnlockCallback(data);
    }

    /// @dev Executes exact self-call calldata inside the core session. A valid
    /// quote reverts with `VFR__QuoteResult`; this layer attaches measured gas
    /// and reverts again to unwind the enclosing unlock. Other errors bubble.
    /// @param data ABI calldata for the selected self-only quote function.
    function _quoteUnlockCallback(bytes calldata data) internal returns (bytes memory) {
        uint256 gasBefore = gasleft();

        // Low-level self-call satisfies `selfOnly` and captures the quote revert.
        (bool success, bytes memory reason) = address(this).call(data);
        assert(!success);

        // Selector + two ABI words is exactly 68 bytes.
        if (_selector(reason) == Errors.VFR__QuoteResult.selector && reason.length == 68) {
            uint256 amountOut;

            // bytes header (0x20) + error selector (0x04) = first argument at 0x24.
            assembly ("memory-safe") {
                amountOut := mload(add(reason, 0x24))
            }

            revert Errors.VFR__QuoteResult(amountOut, gasBefore - gasleft());
        }

        _bubble(reason);
    }

    /// @dev Decodes the quote carrier caught after `ViFiCore.unlock` reverts;
    /// malformed carriers and genuine failures bubble unchanged.
    /// @param reason ABI revert data returned by the failed core unlock.
    /// @return amountOut The positive transient output delta produced by the primitive.
    /// @return gasEstimate Gas consumed by the callback simulation path.
    function _parseQuoteResult(bytes memory reason) internal pure returns (uint256 amountOut, uint256 gasEstimate) {
        if (_selector(reason) != Errors.VFR__QuoteResult.selector || reason.length != 68) _bubble(reason);

        // Payload arguments start at 0x24 and 0x44 after the bytes header.
        assembly ("memory-safe") {
            amountOut := mload(add(reason, 0x24))
            gasEstimate := mload(add(reason, 0x44))
        }
    }

    /// @dev Reads the selector from ABI revert data, or zero when absent.
    function _selector(bytes memory reason) private pure returns (bytes4 selector) {
        if (reason.length < 4) return bytes4(0);
        assembly ("memory-safe") {
            selector := mload(add(reason, 0x20))
        }
    }

    /// @dev Reverts with the original payload unchanged.
    function _bubble(bytes memory reason) internal pure {
        assembly ("memory-safe") {
            revert(add(reason, 0x20), mload(reason))
        }
    }
}
