// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VARQHook} from "src/hooks/VARQHook.sol";
import {IHookEvents} from "@uniswap-hooks/src/interfaces/IHookEvents.sol";
import {SafeCast} from "v4-core/src/libraries/SafeCast.sol";
import {BeforeSwapDelta, toBeforeSwapDelta} from "v4-core/src/types/BeforeSwapDelta.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";

// Reaches the hook through the src remapping. ViFiFactory imports the hook by that path too, and a hook listed by its
// file path besides would compile as a second source unit the scene cannot resolve, as measured.
contract VARQHookHarness is VARQHook {
    using SafeCast for uint256;

    constructor(IPoolManager _poolManager, MetaVifi _metaVifi, IERC20 _usdc) VARQHook(_poolManager, _metaVifi, _usdc) {}

    // The exact-in contraction door: VARQHook._beforeSwap as BaseHook.beforeSwap runs it (external,
    // onlyPoolManager), its FT-in call running the core's exact-in contraction door; the USDC-in call is kept verbatim.
    function beforeSwapContractionExactInDoor(address sender, PoolKey calldata key, SwapParams calldata params,
        bytes calldata)
        external
        onlyPoolManager
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        V4Currency input = params.zeroForOne ? key.currency0 : key.currency1;
        (uint256 inAmount, uint256 outAmount) = V4Currency.unwrap(input) == address(i_usdc)
            ? i_metaVifi.expansion(currencyId, params.amountSpecified, address(poolManager), "")
            : MetaVifiHarness(address(i_metaVifi)).contractionExactInDoor(
                currencyId, params.amountSpecified, address(poolManager), ""
            );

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

    // The exact-out contraction door: VARQHook._beforeSwap as BaseHook.beforeSwap runs it, its FT-in call running
    // the core's exact-out contraction door; the USDC-in call is kept verbatim.
    function beforeSwapContractionExactOutDoor(address sender, PoolKey calldata key, SwapParams calldata params,
        bytes calldata)
        external
        onlyPoolManager
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        V4Currency input = params.zeroForOne ? key.currency0 : key.currency1;
        (uint256 inAmount, uint256 outAmount) = V4Currency.unwrap(input) == address(i_usdc)
            ? i_metaVifi.expansion(currencyId, params.amountSpecified, address(poolManager), "")
            : MetaVifiHarness(address(i_metaVifi)).contractionExactOutDoor(
                currencyId, params.amountSpecified, address(poolManager), ""
            );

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
}
