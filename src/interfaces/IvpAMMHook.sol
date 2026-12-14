// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {PoolId} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";

/// @notice Interface for the hook behind every currency's vpAMM pool: a constant-product pool whose two
/// reserves are a ledger the hook keeps for each pool, backed by the hook's ERC-6909 claims in the PoolManager
/// @dev Only the core moves reserves, through deposit and withdraw, inside the lock it holds open. The ledger,
/// never a claim balance, sets the price, so tokens sent to the hook do not move it. Fiat tokens sent to the
/// hook as claims stay with the hook and are never counted. Reserves are in the pool key's currency order, in
/// the tokens' own units. The PoolManager's own pool state is not the vpAMM's state: its price stays at the
/// opening price, it reports no liquidity and its Swap event reports zero, so read reserves and priceReserves
/// here, and the HookSwap event, instead. A swap is priced by the hook on the reserves, rounded in the pool's
/// favour, and reverts with vpAMM__InsufficientReserves when its output would take a whole reserve.
/// sqrtPriceLimitX96 is ignored, so a swap's slippage protection must come from the caller's minimum output or
/// maximum input. Only the core may swap; no one may add tick liquidity or donate
interface IvpAMMHook {
    /// @notice Returns the core this hook admits; the factory checks it is the core it registers into
    /// @return The core's address
    function metaVifi() external view returns (address);

    /// @notice Adds a pair of amounts to a pool's reserves
    /// @dev Core only, with the core's lock open. The core must already have paid both amounts to the
    /// PoolManager and minted the same amounts to this hook as claims, so the hook holds claims for its whole
    /// ledger. Reverts with vpAMM__SliceOffPrice unless the amounts sit on the pool's current price, within one
    /// unit of the larger reference reserve, and with vpAMM__ReservesUnbalanced if exactly one reserve would be
    /// zero afterwards. A pool with no price yet, which is a pool never seeded, accepts any pair. Emits
    /// HookModifyLiquidity with both amounts negative, owed by the core
    /// @param key The pool, which must name this hook
    /// @param amount0 The currency0 amount, in the token's own units
    /// @param amount1 The currency1 amount, in the token's own units
    function deposit(PoolKey calldata key, uint256 amount0, uint256 amount1) external;

    /// @notice Takes a pair of amounts out of a pool's reserves and pays them to the core
    /// @dev Core only, with the core's lock open. The amounts must sit on the pool's live ratio, within one
    /// unit of the larger reserve, and must leave both reserves zero or both nonzero; taking a reserve whole
    /// takes the other whole too. Reverts above the ledger. A withdrawal that leaves either reserve under one
    /// microtoken (1e12 units) records the price it started at, which priceReserves then returns until a
    /// deposit lifts both reserves back above that size. Emits HookModifyLiquidity with both amounts positive,
    /// paid to the core
    /// @param key The pool, which must name this hook
    /// @param amount0 The currency0 amount, in the token's own units
    /// @param amount1 The currency1 amount, in the token's own units
    function withdraw(PoolKey calldata key, uint256 amount0, uint256 amount1) external;

    /// @notice Returns a pool's reserves, in the key's currency order
    /// @dev The live ledger, which sizes what a withdrawal or a swap can take. Zero for a pool never seeded
    /// @param id The pool
    /// @return reserve0 The currency0 reserve, in the token's own units
    /// @return reserve1 The currency1 reserve, in the token's own units
    function reserves(PoolId id) external view returns (uint256 reserve0, uint256 reserve1);

    /// @notice Returns the pair of reserves a pool's price is read from, in the key's currency order
    /// @dev The live reserves, except after a withdrawal that left the pool empty or a leg under one microtoken
    /// (1e12 units): then the pair the pool held before that withdrawal, until a deposit leaves both reserves at
    /// or above that size. A swap does not clear it. This is a spot price: a swap moves it, and a caller must
    /// never settle at it
    /// @param id The pool
    /// @return reserve0 The currency0 reserve, in the token's own units
    /// @return reserve1 The currency1 reserve, in the token's own units
    function priceReserves(PoolId id) external view returns (uint256 reserve0, uint256 reserve1);
}
