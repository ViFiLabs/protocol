// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice The ERC-7540 sub-interfaces `vifiUSDC` implements, declared here because the standard
/// is not vendored. Nested under `interfaces/` per AGENTS.md section 1, which puts third-party
/// interfaces in a subfolder of their own.
/// @dev THEY CARRY FUNCTIONS AND DELIBERATELY NOT EVENTS. An interface id is the XOR of its
/// FUNCTION selectors -- events contribute nothing to it (ERC-165) -- so omitting them costs the
/// ids nothing. It also keeps this file outside the event-surface gate, which admits two
/// first-party declaration sites under `src/`; `RedeemRequest` and `OperatorSet` stay in
/// `IVifiUSDC.sol` where that gate expects them.
/// @dev THE IDS ARE COMPUTED, NEVER HARDCODED. `type(IERC7540Redeem).interfaceId` derives from the
/// signatures below, so the value this contract publishes and the surface it actually exposes
/// cannot drift apart. A pasted 4-byte constant can be wrong in a way nothing catches, and a wrong
/// id is worse than no id: an integrator branches on it and takes the async path against a vault
/// that does not implement one.

/// @notice ERC-7540's operator model: a controller may authorise another account to act on its
/// requests and claims.
interface IERC7540Operator {
    /**
     * @notice Grant or revoke authority over requests and claims.
     * @param operator Account to authorize; it cannot be the caller.
     * @param approved True to grant authority.
     * @return success True on success.
     */
    function setOperator(address operator, bool approved) external returns (bool);
    /**
     * @notice Read an operator approval.
     * @param controller Claim owner.
     * @param operator Account to check.
     * @return status True if approved.
     */
    function isOperator(address controller, address operator) external view returns (bool status);
}

/// @notice ERC-7540's asynchronous redemption leg.
/// @dev The three functions that define the async redeem surface. `redeem` and `withdraw` are NOT
/// here: they keep their ERC-4626 selectors and are claimed under that interface's id, which is
/// the standard's own arrangement rather than an omission.
interface IERC7540Redeem {
    /**
     * @notice Escrow shares in the current epoch without fixing a price.
     * @dev The owner or its operator must call. The controller receives the claim and need
     * not accept it. Epoch indices are request ids; zero is never returned. Shares remain
     * in total supply until fulfilment and bear live NAV changes. No positive final payout
     * is guaranteed. A zero-payout request cannot block later payable requests.
     * @param shares 18-decimal shares to escrow.
     * @param controller Account that receives the claim.
     * @param owner Account whose shares enter escrow.
     * @return requestId Shared nonzero epoch index.
     */
    function requestRedeem(uint256 shares, address controller, address owner) external returns (uint256 requestId);

    /**
     * @notice Read shares not yet payable.
     * @dev Live custody losses can return reserved shares to pending payment until backing
     * recovers. Final zero-payout requests report zero.
     * @param requestId Epoch index; invalid indices report zero.
     * @param controller Claim owner.
     * @return pendingShares 18-decimal shares not currently claimable.
     */
    function pendingRedeemRequest(uint256 requestId, address controller) external view returns (uint256 pendingShares);

    /**
     * @notice Read funded shares that current custody backing can pay.
     * @dev Reservations are fixed promises. Live loss can delay payment until backing
     * recovers, without changing the fixed epoch price or obligation.
     * @param requestId Epoch index; invalid indices report zero.
     * @param controller Claim owner.
     * @return claimableShares Currently payable 18-decimal shares.
     */
    function claimableRedeemRequest(uint256 requestId, address controller)
        external
        view
        returns (uint256 claimableShares);
}
