// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The core's upgrade surface. The core runs behind an ERC-1967 proxy with UUPS upgrades
/// @dev The upgrader calls upgradeToAndCall on the proxy. That call reverts while a v4 lock is open, inside
/// a guarded call, and for a logic contract whose upgrader() is another account. An upgrade can replace the
/// other immutables the core was deployed with, and it can also remove the upgrader check
interface ICoreUpgrade {
    /// @notice Writes the state a new proxy starts with
    /// @dev Runs once, inside the proxy's construction. The implementation itself can never be initialized
    /// @param ramp The venue cap ramp: initial and step and ceiling in bps of the float, window in seconds
    function initialize(DataTypes.RampParams memory ramp) external;

    /// @notice Returns the only address that may upgrade the core
    /// @dev Fixed in the logic contract's code: a new logic contract answers it before the proxy points at it
    /// @return The upgrade timelock
    function upgrader() external view returns (address);
}
