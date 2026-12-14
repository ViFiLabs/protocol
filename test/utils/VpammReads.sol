// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {IvpAMMHook} from "src/interfaces/IvpAMMHook.sol";
import {vpAMMMath} from "src/math/vpAMMMath.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";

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

    /// @dev What a live or closed currency's vpAMM must satisfy at rest, as the first failure found or the empty
    /// string: the hook's redemption-token ledger is the core's `xR`, its legs are both zero or both nonzero, its
    /// ERC-6909 claims cover each leg, and the pool always has a pair to read a price from
    function ledgerFailure(DataTypes.Currency memory c, IPoolManager pm) internal view returns (string memory) {
        bool ftIsCurrency0 = V4Currency.unwrap(c.vpammKey.currency0) == address(c.ft);
        (uint256 xR, uint256 yF) = reserves(c.vpammKey, ftIsCurrency0);
        if (xR != c.xR) return "the hook's redemption-token ledger is not X_R";
        if ((xR == 0) != (yF == 0)) return "the hook's legs are not both zero or both nonzero";
        address hook = address(c.vpammKey.hooks);
        uint256 claims0 = pm.balanceOf(hook, c.vpammKey.currency0.toId());
        uint256 claims1 = pm.balanceOf(hook, c.vpammKey.currency1.toId());
        if (claims0 < (ftIsCurrency0 ? yF : xR)) return "the hook's currency0 claims are short of its ledger";
        if (claims1 < (ftIsCurrency0 ? xR : yF)) return "the hook's currency1 claims are short of its ledger";
        (uint256 px, uint256 py) = priceReserves(c.vpammKey, ftIsCurrency0);
        if (px == 0 || py == 0) return "the pool has no pair to price from";
        return "";
    }

    /// @dev The pool's spot price, fiat per redemption token, WAD, rounded up
    function rho(PoolKey memory key, bool ftIsCurrency0) internal view returns (uint256) {
        (uint256 xR, uint256 yF) = priceReserves(key, ftIsCurrency0);
        return vpAMMMath.rhoOf(xR, yF);
    }
}
