// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Curve stableswap-ng factory. Signature call-verified against
/// 0xd2002373543Ce3527023C75e7518C274A51ce712 (selector 0x5bcd3d83).
interface ICurveNGFactory {
    function deploy_plain_pool(
        string calldata name,
        string calldata symbol,
        address[] calldata coins,
        uint256 A,
        uint256 fee,
        uint256 offpegFeeMultiplier,
        uint256 maExpTime,
        uint256 implementationIdx,
        uint8[] calldata assetTypes,
        bytes4[] calldata methodIds,
        address[] calldata oracles
    ) external returns (address pool);

    function pool_count() external view returns (uint256);

    function pool_list(uint256 i) external view returns (address);
}
