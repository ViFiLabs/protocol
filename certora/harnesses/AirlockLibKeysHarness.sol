// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { PoolKey } from "v4-core/src/types/PoolKey.sol";
import { PoolId, PoolIdLibrary } from "v4-core/src/types/PoolId.sol";
import { Currency as V4Currency } from "v4-core/src/types/Currency.sol";
import { MetaVifi, IssAMMHook } from "src/MetaVifi.sol";
import { ViFiFactory } from "src/ViFiFactory.sol";
import { DataTypes } from "src/utils/DataTypes.sol";
import { Errors } from "src/utils/Errors.sol";

// The registration's key checks on a scene of their own. AirlockLib keeps them private (_checkKeys, which its
// registerCurrency runs on the Currency it is handed), so this contract holds a word-for-word copy of _checkKeys,
// _checkHookKey and _sorted, run in this contract's context as the library's ran by delegatecall in the core's; the
// copy holds only as long as it matches the library's text. PoolKey is imported so that a spec can name the type of
// the key a hook reports. Holds no state.
contract AirlockLibKeysHarness {
    function checkKeys(bytes32 id, DataTypes.Currency memory c, address usdc) external view {
        _checkKeys(id, c, usdc);
    }

    // AirlockLib._checkKeys, word for word.
    function _checkKeys(bytes32 id, DataTypes.Currency memory c, address usdc) private view {
        (address lo, address hi) = _sorted(address(c.ft), address(c.rt));
        if (
            V4Currency.unwrap(c.vpammKey.currency0) != lo || V4Currency.unwrap(c.vpammKey.currency1) != hi
                || c.ftIsCurrency0 != (lo == address(c.ft))
                || address(c.vpammKey.hooks) != ViFiFactory(MetaVifi(address(this)).factory()).vpammHook()
        ) revert Errors.Core__KeyMismatch(id);
        _checkHookKey(id, c.ssammKey, address(c.ft), c.rwaFiat);
        if (c.varqKey.fee != 0) revert Errors.Core__KeyMismatch(id);
        _checkHookKey(id, c.varqKey, address(c.ft), usdc);
    }

    // AirlockLib._checkHookKey, word for word.
    function _checkHookKey(bytes32 id, PoolKey memory key, address a, address b) private view {
        (address lo, address hi) = _sorted(a, b);
        address hook = address(key.hooks);
        if (
            hook == address(0) || V4Currency.unwrap(key.currency0) != lo || V4Currency.unwrap(key.currency1) != hi
                || PoolId.unwrap(PoolIdLibrary.toId(IssAMMHook(hook).poolKey()))
                    != PoolId.unwrap(PoolIdLibrary.toId(key))
        ) revert Errors.Core__KeyMismatch(id);
    }

    // AirlockLib._sorted, word for word.
    function _sorted(address a, address b) private pure returns (address, address) {
        return a < b ? (a, b) : (b, a);
    }
}
