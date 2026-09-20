// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice The ERC-7540 sub-interfaces `vifiUSDC` implements, declared here because the standard
/// is not vendored. Nested under `interfaces/` per AGENTS.md section 1, which puts third-party
/// interfaces in a subfolder of their own.
/// @dev THEY CARRY FUNCTIONS AND DELIBERATELY NOT EVENTS. An interface id is the XOR of its
/// FUNCTION selectors -- events contribute nothing to it (ERC-165) -- so omitting them costs the
/// ids nothing. It also keeps this file outside the event-surface gate, which admits exactly three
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
    function setOperator(address operator, bool approved) external returns (bool);
    function isOperator(address controller, address operator) external view returns (bool status);
}

/// @notice ERC-7540's asynchronous redemption leg.
/// @dev The three functions that define the async redeem surface. `redeem` and `withdraw` are NOT
/// here: they keep their ERC-4626 selectors and are claimed under that interface's id, which is
/// the standard's own arrangement rather than an omission.
interface IERC7540Redeem {
    function requestRedeem(uint256 shares, address controller, address owner) external returns (uint256 requestId);

    function pendingRedeemRequest(uint256 requestId, address controller) external view returns (uint256 pendingShares);

    function claimableRedeemRequest(uint256 requestId, address controller)
        external
        view
        returns (uint256 claimableShares);
}
