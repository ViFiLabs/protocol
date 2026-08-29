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
}
