// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";

/// @notice Interface for the contracts the core is bound to
interface IBindings {
    /// @notice Binds the vifiUSDC vault, the only address that may move float in or out
    /// @dev Governance only. Callable once. The core is built before the vault, so this cannot be a
    /// constructor argument. The float holds real USDC, so nothing may re-point the vault afterward
    /// @param vault_ The vault
    function setVault(address vault_) external;

    /// @notice Binds the currency factory
    /// @dev Governance only. Callable once, for the same reason as setVault: registerCurrency moves real USDC
    /// out of the float
    /// @param factory_ The factory
    function setFactory(address factory_) external;

    /// @notice Binds VifiKeeper
    /// @dev Governance only. Callable once. The keeper is the only address that may run realization and
    /// termination, so no role can take those doors away from it or share them
    /// @param keeper_ The keeper
    function setKeeper(address keeper_) external;

    /// @notice Returns the factory, the only address that may call registerCurrency
    /// @return The factory, or zero before setFactory
    function factory() external view returns (address);

    /// @notice Returns the keeper, the only address that may call the keeper doors
    /// @return The keeper, or zero before setKeeper
    function keeper() external view returns (address);

    /// @notice Returns VifiGovernance, the authority behind every governance door of the core
    /// @dev Public so a factory can read it off the core it is built against
    /// @return The governance contract
    function governance() external view returns (address);

    /// @notice Returns the USDC token the core custodies
    /// @return The token
    function usdc() external view returns (IERC20);

    /// @notice Returns the Uniswap v4 PoolManager that holds the core's pools
    /// @return The pool manager
    function poolManager() external view returns (IPoolManager);

    /// @notice Returns the single AYC venue of the earlier design
    /// @dev Deprecated. The registry in IAYCRegistry replaces it
    /// @return The venue, or zero
    function adapter() external view returns (BaseAYCAdapter);
}
