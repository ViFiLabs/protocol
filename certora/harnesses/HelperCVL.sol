// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {BalanceDelta, BalanceDeltaLibrary, toBalanceDelta as packBalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {
    BeforeSwapDelta,
    BeforeSwapDeltaLibrary,
    toBeforeSwapDelta as packBeforeSwapDelta
} from "v4-core/src/types/BeforeSwapDelta.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";

// Bridges for the packed v4 types and value types the hook scenes read, which CVL cannot unpack or build itself.
contract HelperCVL {
    // BalanceDelta packs amount0 in the high 128 bits and amount1 in the low 128 bits.
    function amount0(BalanceDelta delta) external pure returns (int128) {
        return BalanceDeltaLibrary.amount0(delta);
    }

    function amount1(BalanceDelta delta) external pure returns (int128) {
        return BalanceDeltaLibrary.amount1(delta);
    }

    function toBalanceDelta(int128 a0, int128 a1) external pure returns (BalanceDelta) {
        return packBalanceDelta(a0, a1);
    }

    // BeforeSwapDelta packs the specified delta in the high 128 bits and the unspecified delta in the low ones.
    function getSpecifiedDelta(BeforeSwapDelta delta) external pure returns (int128) {
        return BeforeSwapDeltaLibrary.getSpecifiedDelta(delta);
    }

    function getUnspecifiedDelta(BeforeSwapDelta delta) external pure returns (int128) {
        return BeforeSwapDeltaLibrary.getUnspecifiedDelta(delta);
    }

    function toBeforeSwapDelta(int128 specified, int128 unspecified) external pure returns (BeforeSwapDelta) {
        return packBeforeSwapDelta(specified, unspecified);
    }

    function unwrapCurrency(Currency currency) external pure returns (address) {
        return Currency.unwrap(currency);
    }

    // The pool id is the keccak of the encoded key, which CVL cannot compute from a PoolKey.
    function toPoolId(PoolKey memory key) external pure returns (PoolId) {
        return PoolIdLibrary.toId(key);
    }
}
