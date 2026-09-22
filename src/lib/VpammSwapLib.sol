// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";

/// @notice The vpAMM swap leg, as `MetaVifi`'s own call rather than the router's.
/// @dev IT MOVED BACK, AND THE REASON IS THE DOOR. `ViFiRouter` held this machinery (recoverable
/// at `70ea3d6` in its first home, then on the router); `VpammHook` has to tell the core's own
/// swap apart from an outsider's, and v4 hands a hook the address that CALLED
/// `poolManager.swap` (`Hooks.sol:256`, in the PoolManager's own frame). With the
/// router unlocking, that address was the router -- a PERMISSIONLESS contract -- so the hook
/// either trusted the router's own `onlyMetaVifi` gate or the core had to assert authorization
/// out of band through a transient flag. With the core making the call itself, `sender` IS the
/// core and the hook's whole gate is one comparison against an immutable. The classification
/// stops being something a caller asserts and becomes a fact about who made the call.
/// @dev THE CORE UNLOCKS HERE, BUT THE GATE DOES NOT DEPEND ON THAT. A route whose earlier hop
/// already took v4's lock would make `unlock` revert `AlreadyUnlocked`; the core would then swap
/// inside someone else's lock and `sender == i_core` would still hold.
/// @dev EXTERNAL, SO IT IS A DELEGATECALL AND NOT AN INLINE COPY -- the same EIP-170 lever
/// `WaterfallLib`, `AirlockLib` and `TerminationLib` use, and the reason `MetaVifi` can take this
/// back at all. Every `address(this)` below is `MetaVifi`, so the lock, the deltas and the token
/// custody are all the core's.
/// @dev THE ROUTER KEEPS ITS OWN COPY FOR THE ssAMM and that duplication is deliberate. Only the
/// vpAMM is behind a door; the ssAMM's retail route stays the router's, and collapsing the two
/// would put the core in the path of a swap it has no reason to be in.
library VpammSwapLib {
    using SafeERC20 for IERC20;
    using TransientStateLibrary for IPoolManager;

    error IncompleteFill(uint256 filled, uint256 requested);

    /// @dev NO `swapper` FIELD, WHICH IS THE SIMPLIFICATION THE MOVE BOUGHT. The router had to
    /// carry one because it settled out of `MetaVifi`'s balance and therefore needed an
    /// allowance -- which is why `expansion` and `contraction` each wrapped their leg in
    /// `forceApprove` calls. The core settles out of its own balance, so the payer is always
    /// `address(this)` and both the field and the approvals go.
    struct SwapCallbackParams {
        PoolKey key;
        SwapParams swap;
    }

    /// @notice Swap `key` and assert the fill, unlocking v4 as the core itself.
    /// @dev ASSERTS THE FILL RATHER THAN TRUSTING IT. `Pool.swap` exits its loop the moment
    /// price reaches `sqrtPriceLimitX96` and books `amountSpecified - amountSpecifiedRemaining`
    /// rather than reverting, so a short fill is reachable on a small-liquidity pool even under
    /// the MIN/MAX bound below. `expansion` swaps ALL the R it just minted and `contraction`
    /// needs the real `rOut` or its redemption books the wrong `Delta_U`, so a short fill has to
    /// be a revert rather than a quietly smaller return.
    function swapExactly(IPoolManager poolManager, PoolKey memory key, bool zeroForOne, int256 amountSpecified)
        external
        returns (uint256 paid, uint256 received)
    {
        SwapParams memory params = SwapParams({
            zeroForOne: zeroForOne,
            amountSpecified: amountSpecified,
            sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
        });
        bytes memory result = poolManager.unlock(abi.encode(SwapCallbackParams({key: key, swap: params})));
        (paid, received) = abi.decode(result, (uint256, uint256));

        bool exactInput = amountSpecified < 0;
        uint256 requested = uint256(exactInput ? -amountSpecified : amountSpecified);
        uint256 filled = exactInput ? paid : received;
        if (filled != requested) revert IncompleteFill(filled, requested);
    }

    /// @notice The body of `MetaVifi.unlockCallback`: run the queued swap, square both legs.
    /// @dev SETTLE-OR-TAKE OFF v4's OWN TRANSIENT DELTA, so this does not need to know which of
    /// the two currencies is R and which is F. The sign of the delta is the answer.
    function settleSwap(IPoolManager poolManager, bytes calldata data) external returns (bytes memory) {
        SwapCallbackParams memory p = abi.decode(data, (SwapCallbackParams));
        poolManager.swap(p.key, p.swap, "");
        uint256 paid = _settle(poolManager, p.key.currency0) + _settle(poolManager, p.key.currency1);
        uint256 received = _take(poolManager, p.key.currency0) + _take(poolManager, p.key.currency1);
        return abi.encode(paid, received);
    }

    /// @dev Pays the leg the core owes, out of the core's own balance.
    function _settle(IPoolManager poolManager, V4Currency leg) private returns (uint256 paid) {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed >= 0) return 0;
        paid = uint256(-owed);
        poolManager.sync(leg);
        IERC20(V4Currency.unwrap(leg)).safeTransfer(address(poolManager), paid);
        poolManager.settle();
    }

    /// @dev Collects the leg the core is owed, to the core.
    function _take(IPoolManager poolManager, V4Currency leg) private returns (uint256 received) {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed <= 0) return 0;
        received = uint256(owed);
        poolManager.take(leg, address(this), received);
    }
}
