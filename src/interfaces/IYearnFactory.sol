// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Yearn v3.0.4 vault factory. Selector 0xb4aeee77, call-verified.
interface IYearnFactory {
    function deploy_new_vault(
        address asset,
        string calldata name,
        string calldata symbol,
        address roleManager,
        uint256 profitMaxUnlockTime
    ) external returns (address vault);

    function name() external view returns (string memory);

    function apiVersion() external view returns (string memory);
}
