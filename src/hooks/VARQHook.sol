// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {BaseHook} from "@uniswap-hooks/src/base/BaseHook.sol";
import {IHookEvents} from "@uniswap-hooks/src/interfaces/IHookEvents.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {SafeCast} from "v4-core/src/libraries/SafeCast.sol";
import {BeforeSwapDelta, toBeforeSwapDelta} from "v4-core/src/types/BeforeSwapDelta.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {IVARQCallback} from "src/interfaces/IVARQCallback.sol";
import {MetaVifi} from "src/MetaVifi.sol";

/*
__      __             _    _             _
\ \    / /            | |  | |           | |
 \ \  / /_ _ _ __ __ _| |__| | ___   ___ | | __
  \ \/ / _` | '__/ _` |  __  |/ _ \ / _ \| |/ /
   \  / (_| | | | (_| | |  | | (_) | (_) |   <
    \/ \__,_|_|  \__, |_|  |_|\___/ \___/|_|\_\
                    | |
                    |_|
*/

/// @notice The hook for one currency's VARQ pool: a fee-0 v4 pool over USDC and the currency's FT with
/// no liquidity. Each swap runs MetaVifi.expansion (USDC in) or MetaVifi.contraction (FT in) and returns
/// the whole trade as its delta, so any v4 router can route through it like any other pool
/// @dev Never opens a lock; the swap runs inside the swapper's. The core takes its input through
/// varqCallback, which this hook pays out of the PoolManager, and sends its output here, which this hook
/// settles into the PoolManager. Both net against the returned delta, so the hook ends every swap with no
/// balance and no open delta.
/// @dev Serves one pool. Only the core's bound factory may initialize a key naming it, only the first
/// key binds, and the factory binds the currency id once through bind.
/// @dev Routers should settle the swap's input before the swap (SETTLE ahead of the swap, not SETTLE_ALL
/// after it), for a direct FT sell and for a USDC buy. The hook takes the swap's input out of the
/// PoolManager inside beforeSwap, so if the input is settled afterwards the take can draw only on what the
/// PoolManager already holds: a large FT sell reverts, and so does a USDC buy, exact-in or exact-out, when
/// the PoolManager holds less USDC than the input. An exact-out buy that settles its maximum input first takes
/// the unused USDC back in the same unlock.
/// @dev Supports exact-in and exact-out. On exact-out the core delivers exactly the requested output and
/// rounds the input it charges up.
contract VARQHook is BaseHook, IVARQCallback {
    using SafeERC20 for IERC20;
    using SafeCast for uint256;

    /// @notice varqCallback was called by an address other than the core
    error NotMetaVifi();
    /// @notice bind or a pool initialization came from an address other than the core's bound factory
    error NotFactory();
    /// @notice bind was called a second time
    error AlreadyBound();
    /// @notice A second pool key named this hook
    error AlreadyInitialized();
    /// @notice Someone tried to add liquidity; the hook prices every swap itself
    error LiquidityNotAllowed();
    /// @notice The key has no USDC leg or charges a pool fee
    error KeyNotVARQ();

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     State variables                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    MetaVifi internal immutable i_metaVifi;
    IERC20 internal immutable i_usdc;

    /// @dev The one key this hook serves, written by _beforeInitialize.
    PoolKey internal boundKey;

    /// @notice The currency this pool trades, written once by the factory through bind
    bytes32 public currencyId;

    /// @dev Takes no factory and no id, so the mined address depends only on the PoolManager, the core and
    /// USDC, all known before the currency exists.
    constructor(IPoolManager _poolManager, MetaVifi _metaVifi, IERC20 _usdc) BaseHook(_poolManager) {
        i_metaVifi = _metaVifi;
        i_usdc = _usdc;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    External functions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Binds the currency id, once. Only the core's bound factory may call
    /// @dev The factory is read from the core at call time, so the core's one-shot setFactory is the only
    /// authority
    function bind(bytes32 id) external {
        if (msg.sender != i_metaVifi.factory()) revert NotFactory();
        if (currencyId != bytes32(0)) revert AlreadyBound();
        currencyId = id;
    }

    /// @inheritdoc IVARQCallback
    /// @dev Core only, reached from this hook's own beforeSwap. Pays the core out of the PoolManager; the
    /// returned swap delta charges that to the swapper.
    function varqCallback(bytes32, address token, uint256 amountOwed, bytes calldata) external {
        if (msg.sender != address(i_metaVifi)) revert NotMetaVifi();
        poolManager.take(V4Currency.wrap(token), address(i_metaVifi), amountOwed);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Hooks                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Admits only the core's bound factory, binds the first key and refuses any later one. The key
    /// must have a USDC leg and no pool fee, since the fee is charged inside expansion and contraction.
    /// MetaVifi.registerCurrency checks the FT leg against the registry entry.
    function _beforeInitialize(address sender, PoolKey calldata key, uint160) internal override returns (bytes4) {
        if (sender != i_metaVifi.factory()) revert NotFactory();
        if (address(boundKey.hooks) != address(0)) revert AlreadyInitialized();
        if (
            key.fee != 0
                || (V4Currency.unwrap(key.currency0) != address(i_usdc)
                    && V4Currency.unwrap(key.currency1) != address(i_usdc))
        ) revert KeyNotVARQ();
        boundKey = key;
        return this.beforeInitialize.selector;
    }

    function _beforeAddLiquidity(address, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        internal
        pure
        override
        returns (bytes4)
    {
        revert LiquidityNotAllowed();
    }

    /// @dev USDC in runs expansion, FT in runs contraction; this settles the core's output into the
    /// PoolManager. The delta follows BaseCustomCurve: the input leg is positive and repays the hook's take,
    /// the output leg is negative and consumes its settle. The specified leg cancels amountSpecified
    /// exactly, since the core uses the whole exact-in input and delivers the whole exact-out output, so v4
    /// has nothing left to swap against the empty pool.
    /// @dev Emits HookSwap with the swap's real amounts, ordered by currency and signed as IHookEvents
    /// defines: positive for the input leg, negative for the output leg. The PoolManager's own Swap event
    /// reports zero here, so indexers read volume and direction from HookSwap, as for ssAMMHook. Both fee
    /// fields are zero: the fee is charged inside expansion and contraction.
    /// @dev sqrtPriceLimitX96 is ignored: the hook zeroes the swap amount, so v4 never checks it. A
    /// swapper's slippage protection must come from the router's minimum output or maximum input.
    function _beforeSwap(address sender, PoolKey calldata key, SwapParams calldata params, bytes calldata)
        internal
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        (V4Currency input, V4Currency output) =
            params.zeroForOne ? (key.currency0, key.currency1) : (key.currency1, key.currency0);
        (uint256 inAmount, uint256 outAmount) = V4Currency.unwrap(input) == address(i_usdc)
            ? i_metaVifi.expansion(currencyId, params.amountSpecified, address(this), "")
            : i_metaVifi.contraction(currencyId, params.amountSpecified, address(this), "");

        poolManager.sync(output);
        IERC20(V4Currency.unwrap(output)).safeTransfer(address(poolManager), outAmount);
        poolManager.settle();

        (int128 amount0, int128 amount1) = input == key.currency0
            ? (inAmount.toInt128(), -outAmount.toInt128())
            : (-outAmount.toInt128(), inAmount.toInt128());
        emit IHookEvents.HookSwap(PoolId.unwrap(PoolIdLibrary.toId(key)), sender, amount0, amount1, 0, 0);

        // The specified leg is the input on exact-in and the output on exact-out.
        BeforeSwapDelta delta = params.amountSpecified < 0
            ? toBeforeSwapDelta(inAmount.toInt128(), -(outAmount.toInt128()))
            : toBeforeSwapDelta(-(outAmount.toInt128()), inAmount.toInt128());
        return (this.beforeSwap.selector, delta, 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Getter functions                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function getHookPermissions() public pure override returns (Hooks.Permissions memory p) {
        p.beforeInitialize = true;
        p.beforeAddLiquidity = true;
        p.beforeSwap = true;
        p.beforeSwapReturnDelta = true;
    }

    /// @notice Returns the core this hook runs its swaps against; the factory checks it is the core it
    /// registers into
    function metaVifi() external view returns (MetaVifi) {
        return i_metaVifi;
    }

    /// @notice Returns the USDC this hook expects on its key; the factory checks it is the core's
    function usdc() external view returns (IERC20) {
        return i_usdc;
    }

    /// @notice Returns the key this hook is bound to; zero until the pool is initialized
    function poolKey() external view returns (PoolKey memory) {
        return boundKey;
    }
}
