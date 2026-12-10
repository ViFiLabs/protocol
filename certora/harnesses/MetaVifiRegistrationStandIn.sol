// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";

// The core as the factory's registration door calls it: its keeper, its USDC and the registration, which records
// nothing. Its storage is free, so the keeper and the USDC are any addresses; it calls nothing out.
contract MetaVifiRegistrationStandIn {
    address public keeper;
    address public usdc;

    function registerCurrency(bytes32, DataTypes.Currency memory, GenesisMath.Genesis memory, uint256) external {}
}
