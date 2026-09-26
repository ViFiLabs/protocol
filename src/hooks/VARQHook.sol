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

/// @notice One currency's VARQ pool (D107): a fee-0 v4 pool over USDC and the currency's FT with
/// no liquidity, whose `beforeSwap` runs `MetaVifi.expansion` (USDC in) or `MetaVifi.contraction`
/// (FT in) and returns the whole trade as its delta. Any v4 router can walk it, so hop one of a
/// USDC to fiat route is a pool like hop two.
/// @dev IT NEVER UNLOCKS (D104). The swap arrives inside the swapper's lock; the core pulls its
/// input through `varqCallback`, where this hook takes it out of the PoolManager to the core, and
/// transfers its output here, where this hook settles it into the PoolManager. Both moves net
/// against the returned delta, so the hook ends every swap with no balance and no open delta.
/// @dev ONE HOOK SERVES ONE POOL. `_beforeInitialize` admits only the core's bound factory, binds
/// the first key and refuses every later one, and the factory binds the currency id once through
/// `bind`. So no one but the factory can initialize a key naming this hook, and the factory can
/// initialize only one. A rival pool naming another hook never reaches the core as this one.
/// @dev DIRECT FT SELLS SHOULD SETTLE FIRST. The hook takes the swap's input out of the
/// PoolManager inside `beforeSwap`, before the router settles it. In swap-first order the take
/// draws on what the PoolManager already holds of that token. For USDC that is ample; for FT it is
/// only the vpAMM's `Y_F` plus the ssAMM's FT, so a direct FT to USDC trade larger than that
/// reverts. A router that settles the FT by its explicit amount before the swap (in the v4 router
/// actions, `SETTLE` ahead of the swap rather than `SETTLE_ALL` after it) has no such bound.
/// @dev BOTH EXACT-IN AND EXACT-OUT (D125). On exact-out the core delivers exactly the requested
/// output and charges an input rounded up to produce it (D120), so v4's `amountToSwap` lands on zero.
contract VARQHook is BaseHook, IVARQCallback {
    using SafeERC20 for IERC20;
    using SafeCast for uint256;

    /// @notice `varqCallback` was called by an address other than the core.
    error NotCore();
    /// @notice `bind` or a pool initialization came from an address other than the core's bound
    /// factory.
    error NotFactory();
    /// @notice `bind` was called a second time.
    error AlreadyBound();
    /// @notice A second pool key named this hook.
    error AlreadyInitialized();
    /// @notice Someone tried to add tick liquidity; the hook prices every swap itself.
    error LiquidityNotAllowed();
    /// @notice The key has no USDC leg or charges a pool fee.
    error KeyNotVARQ();

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     State variables                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    MetaVifi internal immutable i_metaVifi;
    IERC20 internal immutable i_usdc;

    /// @dev The one key this hook serves, written by `_beforeInitialize`.
    PoolKey internal boundKey;

    /// @notice The currency this pool trades, written once by the factory through `bind`.
    bytes32 public currencyId;

    /// @dev The constructor takes no factory and no id, so the mined CREATE2 address depends only
    /// on the PoolManager, the core and USDC, all known before the currency exists.
    constructor(IPoolManager _poolManager, MetaVifi _metaVifi, IERC20 _usdc) BaseHook(_poolManager) {
        i_metaVifi = _metaVifi;
        i_usdc = _usdc;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    External functions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Binds the currency id, once, from the factory that opened this pool.
    /// @dev The factory is read off the core at call time, so the hook needs no factory address
    /// of its own and the core's one-shot `setFactory` is the only authority.
    function bind(bytes32 id) external {
        if (msg.sender != i_metaVifi.factory()) revert NotFactory();
        if (currencyId != bytes32(0)) revert AlreadyBound();
        currencyId = id;
    }

    /// @notice Pays the core its input by taking it out of the PoolManager, inside the swap this
    /// hook is running. The returned `beforeSwap` delta repays the take from the swapper.
    /// @dev Only the core calls it, and the core calls it only on its own `msg.sender`, which is
    /// this hook inside `_beforeSwap`.
    function varqCallback(bytes32, address token, uint256 amountOwed, bytes calldata) external {
        if (msg.sender != address(i_metaVifi)) revert NotCore();
        poolManager.take(V4Currency.wrap(token), address(i_metaVifi), amountOwed);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Hooks                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Admits only the core's bound factory, then binds the first key and refuses every later
    /// one. The key must carry USDC and no pool fee, since gamma is charged inside expansion and
    /// contraction. The FT leg is checked by `MetaVifi.registerCurrency`, which compares this key
    /// with the entry's.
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

    /// @dev USDC in is expansion, FT in is contraction. The core takes its input through
    /// `varqCallback` and transfers its output here; this settles the output into the
    /// PoolManager. The delta follows `BaseCustomCurve._beforeSwap`'s convention in both modes: the
    /// input leg is positive and repays the hook's take, the output leg is negative and consumes
    /// its settle. Exact-in names the input as the specified leg, `(+in, -out)`; exact-out names the
    /// output, `(-out, +in)` (D125). Either way the specified delta cancels `amountSpecified`
    /// exactly, since the core consumes the whole exact-in input and delivers the whole exact-out
    /// output, so v4 is left nothing to swap against the empty pool and `Hooks.beforeSwap`'s
    /// `HookDeltaExceedsSwapAmount` cannot fire.
    /// @dev Emits OpenZeppelin's `HookSwap` with the swap's real amounts, ordered by currency. The
    /// PoolManager's own `Swap` event reports the pool's swap, which is zero here because this hook
    /// prices every swap itself, so indexers read volume from `HookSwap`, the same event ssAMMHook
    /// emits through `BaseCustomCurve`. Both fee fields are zero: γ is charged inside expansion and
    /// contraction, not as a hook LP fee.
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
            ? (inAmount.toInt128(), outAmount.toInt128())
            : (outAmount.toInt128(), inAmount.toInt128());
        emit IHookEvents.HookSwap(PoolId.unwrap(PoolIdLibrary.toId(key)), sender, amount0, amount1, 0, 0);

        // The specified leg is the input on exact-in and the output on exact-out (D125).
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

    /// @notice The core this hook runs its swaps against. The factory checks it names the core it
    /// registers into.
    function metaVifi() external view returns (MetaVifi) {
        return i_metaVifi;
    }

    /// @notice The dollar leg this hook expects on its key. The factory checks it is the core's.
    function usdc() external view returns (IERC20) {
        return i_usdc;
    }

    /// @notice The key this hook is bound to, zero until the pool is initialized.
    function poolKey() external view returns (PoolKey memory) {
        return boundKey;
    }
}
