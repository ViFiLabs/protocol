// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Decoder for ViFi's `(uint256[],bytes[])` plan encoding.
library PlanDecoder {
    /// @dev Uses Solidity's ABI decoder so malformed offsets, lengths, and item
    /// bounds revert before the router dispatches any action.
    /// @param data ABI encoding of `(uint256[] actions, bytes[] params)`.
    /// @return actions Ordered ViFi action codes.
    /// @return params One encoded params tuple per action.
    function decodePlan(bytes calldata data) internal pure returns (uint256[] memory actions, bytes[] memory params) {
        return abi.decode(data, (uint256[], bytes[]));
    }
}
