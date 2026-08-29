// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Lifecycle} from "src/libraries/Lifecycle.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Dollars} from "src/utils/Money.sol";

/// @notice Thin wrapper for direct tests of Lifecycle's internal functions.
contract LifecycleHarness {
    using Lifecycle for DataTypes.CoreStorage;

    DataTypes.CoreStorage internal s;

    function seedFloat(uint256 amount) external {
        s.aU = Dollars.wrap(amount);
    }

    function seedRegistration(bytes32 ccy, address fiatProxy) external {
        s.vfes[ccy].config.fiatProxy = fiatProxy;
    }

    function validateRegistration(DataTypes.RegistrationParams calldata params)
        external
        view
        returns (uint256 rwaScale)
    {
        return s._validateRegistration(params);
    }

    function register(DataTypes.RegistrationParams calldata params, uint256 rwaScale) external {
        s.register(params, rwaScale);
    }

    function registrationConfig(bytes32 ccy) external view returns (DataTypes.RegistrationConfig memory) {
        return s.vfes[ccy].config;
    }

    function currencyParams(bytes32 ccy) external view returns (DataTypes.CurrencyParams memory) {
        return s.vfes[ccy].params;
    }

    function bookConfig(bytes32 ccy, bytes32 wrapper) external view returns (DataTypes.BookConfig memory) {
        return s.vfes[ccy].books[wrapper].cfg;
    }

    function currencyIdsLength() external view returns (uint256) {
        return s.currencyIds.length;
    }

    function currencyIdAt(uint256 index) external view returns (bytes32) {
        return s.currencyIds[index];
    }

    function status(bytes32 ccy) external view returns (DataTypes.Status) {
        return s.vfes[ccy].status;
    }
}
