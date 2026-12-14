// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

// RETIRED: CoreLib.rho now reads the hook's reserve ledger, not slot0, so the rho_point and rho_sale rules that use
// this scene no longer model the core. Kept as a record of what was verified; a model of the hook is a follow-up.
//
// Scene helper, never deployed: runs the core's own CoreLib.rho on one currency row whose FT is the vpAMM pool's
// currency0, with this contract standing in for the PoolManager's slot0 read, so a rule can pin the pool price.
contract CoreLibRhoHarness {
    DataTypes.Currency internal row;
    uint160 internal sqrtPrice;

    // rho at a pool price of sqrtPriceX96, FT as currency0
    function rhoAt(uint160 sqrtPriceX96) external returns (uint256) {
        sqrtPrice = sqrtPriceX96;
        row.ftIsCurrency0 = true;
        return CoreLib.rho(IPoolManager(address(this)), row);
    }

    // The PoolManager read behind StateLibrary.getSlot0: slot0's low 160 bits are the sqrt price.
    function extsload(bytes32) external view returns (bytes32) {
        return bytes32(uint256(sqrtPrice));
    }
}
