// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {SqrtPriceMath} from "v4-core/src/libraries/SqrtPriceMath.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

// Scene helper, never deployed: the rate TerminationLib.runTermination hands to terminate, by the core's own CoreLib
// on one currency row. This contract stands in for the PoolManager's slot0 read, so a rule can set the pool price.
contract CoreLibLockRateHarness {
    DataTypes.Currency internal row;
    uint160 internal sqrtPrice;

    function fiatToken() external view returns (address) {
        return address(row.ft);
    }

    function redemptionToken() external view returns (address) {
        return address(row.rt);
    }

    function ftIsCurrency0() external view returns (bool) {
        return row.ftIsCurrency0;
    }

    // The vpAMM pool's key in the row, whose hash names the pool the price is read from
    function vpammKeyOf()
        external
        view
        returns (address currency0, address currency1, uint24 fee, int24 tickSpacing, address hooks)
    {
        PoolKey storage key = row.vpammKey;
        return (
            Currency.unwrap(key.currency0), Currency.unwrap(key.currency1), key.fee, key.tickSpacing, address(key.hooks)
        );
    }

    // The rate a termination would lock at a pool price of sqrtPriceX96, with runTermination's own sum
    function lockRateAt(uint160 sqrtPriceX96) external returns (uint256) {
        sqrtPrice = sqrtPriceX96;
        return CoreLib.pR(row) + CoreLib.rho(IPoolManager(address(this)), row);
    }

    // The pool price v4 leaves once rtAmount of currency0 is sold into one liquidity range with no pool fee
    function priceAfterSale(uint160 sqrtPriceX96, uint128 liquidity, uint256 rtAmount) external pure returns (uint160) {
        return SqrtPriceMath.getNextSqrtPriceFromInput(sqrtPriceX96, liquidity, rtAmount, true);
    }

    // The PoolManager read behind StateLibrary.getSlot0: slot0's low 160 bits are the sqrt price.
    function extsload(bytes32) external view returns (bytes32) {
        return bytes32(uint256(sqrtPrice));
    }
}
