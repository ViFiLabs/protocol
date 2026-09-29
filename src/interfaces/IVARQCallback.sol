// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice The payment callback `MetaVifi.expansion` and `MetaVifi.contraction` make on their
/// caller. The core names what it is owed, asks for it here, and then checks its own balance rose
/// by that much: the v3 swap-callback pattern, since v4 cannot debit another address's balance
/// (D105).
interface IVARQCallback {
    /**
     * @notice Called on `msg.sender` by `MetaVifi.expansion` and `MetaVifi.contraction`. It must
     *         transfer `amountOwed` of `token` to MetaVifi before returning.
     * @dev    The core measures its own balance of `token` before and after this call and reverts
     *         `UnderPaid` when it rose by less than `amountOwed`. Paying more is not refunded.
     *         The call always arrives inside the caller's own v4 lock (the core refuses
     *         `NotInLock` outside one), so an implementation may settle v4 balances here, as a
     *         hook translating a swap does, and it cannot open a second lock:
     *         `PoolManager.unlock` reverts `AlreadyUnlocked`.
     * @param  id          The currency, as `keccak256(bytes(symbol))`.
     * @param  token       The token owed: USDC on an expansion, the currency's FT on a contraction.
     * @param  amountOwed  The whole input, in `token`'s own decimals: USDC 6 dp, FT WAD.
     * @param  data        The bytes the caller passed to the core, returned unchanged.
     */
    function varqCallback(bytes32 id, address token, uint256 amountOwed, bytes calldata data) external;
}
