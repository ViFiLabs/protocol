// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice A Yearn v3.0.4 multi-strategy vault, as produced by `IYearnFactory`.
/// @dev Hand-written for the same reason Curve's is: the vault is Vyper, so the vendor
/// ships no Solidity header to submodule. Every signature here is pinned by the genesis
/// test calling it against the real deployed blueprint — a wrong one reverts there rather
/// than compiling into a silent mismatch.
interface IYearnVault {
    /// @notice Grants `account` the bitfield `role`. Callable only by the role manager the
    /// factory recorded at deployment.
    /// @dev Vyper `Roles` is a flag type; the ABI carries it as `uint256`.
    function set_role(address account, uint256 role) external;

    /// @notice Raises the vault's deposit cap, which a fresh vault sets to zero.
    function set_deposit_limit(uint256 depositLimit) external;

    /// @notice Registers a strategy the vault may allocate debt to.
    function add_strategy(address strategy) external;

    /// @notice Caps how much debt the allocator may push into `strategy`.
    function update_max_debt_for_strategy(address strategy, uint256 newMaxDebt) external;

    /// @notice Moves idle asset into (or out of) `strategy` until its debt is `targetDebt`.
    /// @dev This is the allocator step: it deposits into the strategy, which is what makes
    /// `putFloat` reachable from a vault deposit.
    function update_debt(address strategy, uint256 targetDebt) external returns (uint256);

    function deposit(uint256 assets, address receiver) external returns (uint256);

    function balanceOf(address account) external view returns (uint256);
}
