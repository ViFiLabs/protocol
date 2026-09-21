// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";

/// @notice The adversary `VpammHook` exists to refuse: an outsider that takes v4's lock itself
/// and swaps a registered vpAMM key directly, with no ViFi contract in the path.
/// @dev IT IS THE REAL ATTACK AND NOT A STAND-IN, which is why it is a contract rather than a
/// `vm.prank`. The #178 surface was never "somebody calls a ViFi function"; it was that
/// `poolManager.swap` is permissionless and `MetaVifi.rho(id)` reads the resulting `slot0`. A
/// test that pranked its way through a first-party path would be asserting against a different
/// threat than the one the door closes.
/// @dev IT NEVER SETTLES, AND DOES NOT NEED TO. The hook reverts inside `beforeSwap`, before
/// `Pool.swap` books any delta, so the lock unwinds on the revert and there is nothing to pay.
/// On a pool with no door the swap would land and this would fail v4's own settlement check
/// instead -- which is itself the assertion that the door, not poverty, is what stopped it.
contract OutsiderSwapper is IUnlockCallback {
    IPoolManager public immutable i_poolManager;

    constructor(IPoolManager poolManager_) {
        i_poolManager = poolManager_;
    }

    function swap(PoolKey memory key, bool zeroForOne, int256 amountSpecified) external {
        i_poolManager.unlock(abi.encode(key, zeroForOne, amountSpecified));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (PoolKey memory key, bool zeroForOne, int256 amountSpecified) = abi.decode(data, (PoolKey, bool, int256));
        i_poolManager.swap(
            key,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: amountSpecified,
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );
        return "";
    }
}
