// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The core's upgrade surface. The core runs behind an ERC-1967 proxy with UUPS upgrades
/// @dev The upgrader calls upgradeToAndCall on the proxy. That call reverts while a v4 lock is open, inside
/// a guarded call, and after lockUpgrades. An upgrade can replace every immutable the core was deployed
/// with, and until upgrades are locked it can also replace the upgrader and the lock itself
interface ICoreUpgrade {
    /// @notice Emitted once, when upgrades are locked for good
    event UpgradesLocked();

    /// @notice Writes the state a new proxy starts with
    /// @dev Runs once, inside the proxy's construction. The implementation itself can never be initialized
    /// @param ramp The venue cap ramp: initial and step and ceiling in bps of the float, window in seconds
    function initialize(DataTypes.RampParams memory ramp) external;

    /// @notice Refuses every later upgrade. There is no way back
    /// @dev Only the upgrader
    function lockUpgrades() external;

    /// @notice Returns the only address that may upgrade the core or lock upgrades
    /// @return The upgrade timelock
    function upgrader() external view returns (address);

    /// @notice Returns whether upgrades are locked for good
    /// @return True once lockUpgrades has run
    function upgradesLocked() external view returns (bool);
}
