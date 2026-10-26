// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";

/// @notice Interface for the contracts the core is bound to
interface IBindings {
    /// @notice One-time binding of vifiUSDC, the only address that may move float in or out.
    /// MetaVifi is constructed before vifiUSDC exists (vifiUSDC's constructor takes MetaVifi), so
    /// this cannot be a constructor argument. Admin-gated, and callable only once: the float
    /// custodies real USDC, so nothing may re-point it afterward, the Admin included.
    function setVault(address vault_) external;

    /// @notice One-time binding of the currency factory. Mirrors setVault exactly:
    /// Admin-gated, and callable only once — registerCurrency
    /// moves real USDC out of the float, so nothing may re-point it afterward.
    function setFactory(address factory_) external;

    /// @notice One-time binding of `VifiKeeper`. Mirrors setFactory exactly:
    /// Admin-gated, and callable only once. The keeper is the only address that may run
    /// realization and termination, so nothing may re-point it, the Admin included (D112).
    function setKeeper(address keeper_) external;

    /// @notice ViFiFactory, the only address allowed to call registerCurrency.
    /// Zero until setFactory binds it.
    function factory() external view returns (address);

    /// @notice `VifiKeeper`, the only address allowed to call the eleven keeper doors: `addDepth`,
    /// `removeDepth`, `realizeForLoss`, `markYield`, `declareTermination`, `enforceTermination`,
    /// the four Guarantor doors `addLiquidity`, `requestRemoveLiquidity`, `removeLiquidity` and
    /// `claimBook`, and `sweepssAMM`. Zero until setKeeper binds it, and while it is zero none of
    /// the eleven can run.
    /// @dev IT IS AN ADDRESS AND NOT A ROLE (D112, amended 2026-09-28). A role the Admin controls
    /// could be revoked from the keeper, which would veto realization and termination, or granted
    /// to a second address, which would reach the governance door without the Curator. A one-shot
    /// address gives the Admin neither power.
    /// @dev Appended last, per AGENTS.md section 2.
    function keeper() external view returns (address);

    /// @notice `VifiGovernance`, this core's authority. Public so `ViFiFactory` can read it off
    /// the core it is built against rather than taking one of its own -- the same construction,
    /// and for the same reason, as `poolManager` above: a factory pointed at a governance layer
    /// the core does not answer to would gate admissions against the wrong role table.
    function governance() external view returns (address);

    /// @notice Returns the USDC token the core custodies
    /// @return The token
    function usdc() external view returns (IERC20);

    /// @notice v4's `PoolManager`. PUBLIC, and it is the only one of these four bindings that
    /// is -- `ViFiFactory`'s constructor reads the core's PoolManager off this getter rather
    /// than taking one of its own, so that the factory cannot be pointed at a PoolManager the
    /// core does not use. Narrowing it breaks that construction.
    function poolManager() external view returns (IPoolManager);

    /// @notice DEPRECATED: singleton storage is reserved - use adapters and admissionParams instead.
    function adapter() external view returns (BaseAYCAdapter);
}
