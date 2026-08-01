// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {ViFiRouterStorage} from "src/ViFiRouterStorage.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Core-gated callback boundary for ViFi action and quote sessions.
/// @dev Descends from v4-periphery's `base/SafeCallback.sol`. ViFi binds the
/// gate to `IViFiCore`, inherited through `ViFiRouterStorage`, rather than
/// `IPoolManager`.
abstract contract SafeCallback is ViFiRouterStorage, IUnlockCallback {
    /// @inheritdoc IUnlockCallback
    function unlockCallback(bytes calldata data) external override returns (bytes memory) {
        require(msg.sender == address(i_core), Errors.VFR__NotCore());
        return _unlockCallback(data);
    }

    /// @dev Concrete callback body reached only after the core-only gate.
    function _unlockCallback(bytes calldata data) internal virtual returns (bytes memory);
}
