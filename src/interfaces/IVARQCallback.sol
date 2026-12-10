// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for the payment callback MetaVifi.expansion and MetaVifi.contraction make on their caller
/// @dev v4 cannot debit another address's balance, so the core asks its caller to pay here and then checks
/// that its own balance rose by the amount owed
interface IVARQCallback {
    /// @notice Pays the core the input of an expansion or contraction
    /// @dev Called on msg.sender. Must transfer amountOwed of token to MetaVifi before returning; the core
    /// reverts Core__UnderPaid if its balance rose by less, and does not refund an overpayment. It is always called
    /// while a v4 lock is open, so an implementation may settle v4 balances here, but it cannot open a lock
    /// of its own
    /// @param id The currency, as keccak256(bytes(currencyName))
    /// @param token The token owed: USDC on an expansion, the currency's FT on a contraction
    /// @param amountOwed The whole input, in the token's own decimals: USDC 6 dp, FT WAD
    /// @param data The bytes the caller passed to the core, unchanged
    function varqCallback(bytes32 id, address token, uint256 amountOwed, bytes calldata data) external;
}
