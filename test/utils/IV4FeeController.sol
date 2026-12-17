// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {PoolKey} from "v4-core/src/types/PoolKey.sol";

/// @notice The slice of the Uniswap Foundation's v4 fee controller (the PoolManager's protocol fee controller
/// on Base) that the vpAMM protocol-fee tests read and drive. Test-only: nothing in `src/` calls the controller
interface IV4FeeController {
    function feeSetter() external view returns (address);

    function policy() external view returns (address);

    function POOL_MANAGER() external view returns (address);

    /// @notice The packed protocol fee the controller's policy gives `key` today, low 12 bits for zeroForOne and
    /// high 12 bits for oneForZero, in pips
    function getFee(PoolKey calldata key) external view returns (uint24);

    function setPoolOverride(bytes32 poolId, uint24 fee) external;

    function clearPoolOverride(bytes32 poolId) external;

    /// @notice Permissionless: writes the controller's answer for `key` into the PoolManager
    function triggerFeeUpdate(PoolKey calldata key) external;
}

/// @notice The fee policy the controller delegates to (Uniswap's `V4FeePolicy` on Base)
interface IV4FeePolicy {
    /// @notice The ruleset set for hook, or the zero address when none is set
    function rulesets(address hook) external view returns (address);

    /// @notice The packed protocol fee of a pool that no ruleset prices, in pips
    function defaultFee() external view returns (uint24);
}

/// @notice The PoolManager's owner getter, which `IPoolManager` does not declare
interface IOwned {
    function owner() external view returns (address);
}
