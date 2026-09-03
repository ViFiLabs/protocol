// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Lifecycle} from "src/libraries/Lifecycle.sol";
import {Valuations} from "src/libraries/Valuations.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";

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

    function validateRegistration(DataTypes.RegistrationParams calldata params, address usdc)
        external
        view
        returns (uint256 rwaScale)
    {
        return s._validateRegistration(params, usdc);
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

    function bookScale(bytes32 ccy, bytes32 wrapper) external view returns (uint256) {
        return s.vfes[ccy].books[wrapper].rwaScale;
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

    function seedOpeningState(bytes32 ccy, uint256 sU, uint256 hU, uint256 oR) external {
        DataTypes.VFE storage vfe = s.vfes[ccy];
        vfe.sU = Dollars.wrap(sU);
        vfe.hU = Dollars.wrap(hU);
        vfe.oR = oR;
        vfe.oRTimestamp = uint64(block.timestamp);
    }

    function seedPool(bytes32 ccy, uint256 provision) external {
        Lifecycle._seedPool(s.vfes[ccy], ccy, provision);
    }

    function initializeLBook(bytes32 ccy) external {
        Lifecycle._initializeLBook(s.vfes[ccy]);
    }

    function navLP(bytes32 ccy) external view returns (uint256) {
        return Dollars.unwrap(Valuations.navLP(s.vfes[ccy]));
    }

    function genesisState(bytes32 ccy)
        external
        view
        returns (uint256 sU, uint256 sR, uint256 sF, uint256 xR, uint256 yF, uint256 zF, uint256 hU, uint256 sL)
    {
        DataTypes.VFE storage vfe = s.vfes[ccy];
        return (
            Dollars.unwrap(vfe.sU),
            vfe.sR,
            Fiat.unwrap(vfe.sF),
            vfe.xR,
            Fiat.unwrap(vfe.yF),
            Fiat.unwrap(vfe.zF),
            Dollars.unwrap(vfe.hU),
            vfe.sL
        );
    }
}
