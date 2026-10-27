// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";

/// @notice Interface for the contracts the core is bound to
interface IBindings {
    /// @notice Returns the bound ViFiFactory
    /// @return The factory, or zero before setFactory
    function factory() external view returns (address);

    /// @notice Returns the bound VifiKeeper
    /// @dev A fixed address rather than a role, so governance can neither revoke it nor grant it to a
    /// second address. Every keeper-gated function reverts until it is bound
    /// @return The keeper, or zero before setKeeper
    function keeper() external view returns (address);

    /// @notice Returns the VifiGovernance contract that gates the core
    /// @dev ViFiFactory reads it from here, so the factory and the core check the same roles
    /// @return The governance contract
    function governance() external view returns (address);

    /// @notice Returns the USDC token the core custodies
    /// @return The token
    function usdc() external view returns (IERC20);

    /// @notice Returns the v4 PoolManager the core uses
    /// @dev ViFiFactory reads it from here, so it cannot open pools on a different PoolManager
    /// @return The PoolManager
    function poolManager() external view returns (IPoolManager);

    /// @notice DEPRECATED: singleton storage is reserved - use adapters and admissionParams instead.
    function adapter() external view returns (BaseAYCAdapter);
}
