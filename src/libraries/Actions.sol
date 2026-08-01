// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice ViFi action codes for `abi.encode(uint256[] actions, bytes[] params)` plans.
/// @dev Descends from v4-periphery's `Actions.sol`, but this is ViFi's own
/// sequential wire format. Codes and their parameter tuples are append-only:
/// deprecate a superseded code in place and assign the next free integer to its
/// replacement. Never remove, renumber, or change the tuple behind a code.
library Actions {
    /// @notice `(bytes32 ccy, uint256 amountIn)`.
    uint256 internal constant EXPAND = 0;

    /// @notice `(bytes32 ccy, uint256 amountIn)`.
    uint256 internal constant CONTRACT = 1;

    /// @notice `(bytes32 ccy, bytes32 wrapper, bool synToRwa, uint256 amountIn)`.
    uint256 internal constant SWAP = 2;

    /// @notice `(bytes32 ccy, bytes32 wrapper, int256 sharesDelta, address who)`.
    uint256 internal constant MODIFY_LIQUIDITY = 3;

    /// @notice `(bytes32 ccy, uint256 fiatAmount)`.
    uint256 internal constant CLAIM = 4;

    /// @notice `(bytes32 key, uint256 maxAmount)`.
    uint256 internal constant SETTLE_ALL = 5;

    /// @notice `(bytes32 key, address recipient, uint256 minAmount)`.
    uint256 internal constant TAKE_ALL = 6;
}
