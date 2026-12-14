// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {IvpAMMHook} from "src/interfaces/IvpAMMHook.sol";
import {vpAMMMath} from "src/math/vpAMMMath.sol";

/// @dev What a test reads of a currency's vpAMM: the hook's own ledger, which is the pool's only state. The
/// PoolManager's slot0 and liquidity for the key describe the unused v4 curve and say nothing about the pool.
/// Restated here, apart from `CoreLib`, so a test cannot agree with a wrong core read
library VpammReads {
    using PoolIdLibrary for PoolKey;

    /// @dev The pool's live reserves, redemption tokens then fiat, WAD
    function reserves(PoolKey memory key, bool ftIsCurrency0) internal view returns (uint256 xR, uint256 yF) {
        (uint256 reserve0, uint256 reserve1) = IvpAMMHook(address(key.hooks)).reserves(key.toId());
        (xR, yF) = ftIsCurrency0 ? (reserve1, reserve0) : (reserve0, reserve1);
    }

    /// @dev The pair the pool's price is read from, redemption tokens then fiat, WAD
    function priceReserves(PoolKey memory key, bool ftIsCurrency0) internal view returns (uint256 xR, uint256 yF) {
        (uint256 reserve0, uint256 reserve1) = IvpAMMHook(address(key.hooks)).priceReserves(key.toId());
        (xR, yF) = ftIsCurrency0 ? (reserve1, reserve0) : (reserve0, reserve1);
    }

    /// @dev The pool's sqrt price of currency1 per currency0, Q96, from its price pair, in key order. The
    /// PoolManager's own slot0 holds the opening price and never moves
    function sqrtPriceX96(PoolKey memory key) internal view returns (uint160) {
        (uint256 reserve0, uint256 reserve1) = IvpAMMHook(address(key.hooks)).priceReserves(key.toId());
        return vpAMMMath.sqrtPriceX96Of(reserve0, reserve1);
    }

    /// @dev The pool's spot price, fiat per redemption token, WAD, rounded up
    function rho(PoolKey memory key, bool ftIsCurrency0) internal view returns (uint256) {
        (uint256 xR, uint256 yF) = priceReserves(key, ftIsCurrency0);
        return vpAMMMath.rhoOf(xR, yF);
    }
}
