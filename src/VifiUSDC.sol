// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {IVifiUSDC} from "src/interfaces/IVifiUSDC.sol";
import {VifiUSDCStorage} from "src/VifiUSDCStorage.sol";
import {Errors} from "src/utils/Errors.sol";
import {Dollars} from "src/utils/Money.sol";

/*
         _    __   _   _    _    _____   _____     _____
        (_)  / _| (_) | |  | |  / ____| |  __ \   / ____|
__   __  _  | |_   _  | |  | | | (___   | |  | | | |
\ \ / / | | |  _| | | | |  | |  \___ \  | |  | | | |
 \ V /  | | | |   | | | |__| |  ____) | | |__| | | |____
  \_/   |_| |_|   |_|  \____/  |_____/  |_____/   \_____|
*/

/// @notice Immutable, assetless ViFi USDC share ledger.
/// @dev The contract is an 18d ERC-20 and exposes the ERC-4626-compatible
/// read surface used by the synchronous deposit and asynchronous redeem legs.
/// Those asset-moving legs land in later issues.
contract VifiUSDC is ERC20, VifiUSDCStorage, IVifiUSDC {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  Initializer ( for VifiUSDC )              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    constructor(IViFiCore _core, IERC20Metadata _usdc, address _owner, address _curator, address _guardian)
        ERC20("ViFi USDC", "vifiUSDC")
        VifiUSDCStorage(_core, _usdc, _owner, _curator, _guardian)
    {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Operator model                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IVifiUSDC
    function setOperator(address operator, bool approved) external returns (bool) {
        operators[msg.sender][operator] = approved;
        emit OperatorSet(msg.sender, operator, approved);
        return true;
    }

    /// @dev Converts a 6d asset amount into 18d shares at the current ratio.
    /// A zero-NAV read with outstanding shares returns zero; later deposit code
    /// rejects that degenerate state before it can move value.
    function _convertToShares(uint256 assets) internal view returns (uint256) {
        uint256 supply = totalSupply();
        if (supply == 0) return assets * USDC_TO_WAD_SCALE;

        uint256 nav18 = Dollars.unwrap(i_core.nav());
        if (nav18 == 0) return 0;
        return Math.mulDiv(assets * USDC_TO_WAD_SCALE, supply, nav18);
    }

    /// @dev Converts 18d shares into 6d assets at the current ratio.
    function _convertToAssets(uint256 shares, Math.Rounding rounding) internal view returns (uint256) {
        uint256 supply = totalSupply();
        if (supply == 0) return Math.mulDiv(shares, 1, USDC_TO_WAD_SCALE, rounding);

        uint256 assets18 = Math.mulDiv(shares, Dollars.unwrap(i_core.nav()), supply, rounding);
        return Math.mulDiv(assets18, 1, USDC_TO_WAD_SCALE, rounding);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 User facing Getter functions              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IVifiUSDC
    function isOperator(address controller, address operator) external view returns (bool status) {
        return operators[controller][operator];
    }

    /// @inheritdoc IVifiUSDC
    function asset() external view returns (address assetTokenAddress) {
        return address(i_usdc);
    }

    /// @inheritdoc IVifiUSDC
    function share() external view returns (address shareTokenAddress) {
        return address(this);
    }

    /// @inheritdoc IVifiUSDC
    function totalAssets() external view returns (uint256 totalManagedAssets) {
        return Dollars.unwrap(i_core.nav()) / USDC_TO_WAD_SCALE;
    }

    /// @inheritdoc IVifiUSDC
    function convertToShares(uint256 assets) external view returns (uint256 shares) {
        return _convertToShares(assets);
    }

    /// @inheritdoc IVifiUSDC
    function convertToAssets(uint256 shares) external view returns (uint256 assets) {
        return _convertToAssets(shares, Math.Rounding.Floor);
    }

    /// @inheritdoc IVifiUSDC
    function maxDeposit(address) external pure returns (uint256 maxAssets) {
        return 0;
    }

    /// @inheritdoc IVifiUSDC
    function maxMint(address) external pure returns (uint256 maxShares) {
        return 0;
    }

    /// @inheritdoc IVifiUSDC
    function maxWithdraw(address) external pure returns (uint256 maxAssets) {
        return 0;
    }

    /// @inheritdoc IVifiUSDC
    function maxRedeem(address) external pure returns (uint256 maxShares) {
        return 0;
    }

    /// @inheritdoc IVifiUSDC
    function previewDeposit(uint256 assets) external view returns (uint256 shares) {
        return _convertToShares(assets);
    }

    /// @inheritdoc IVifiUSDC
    function previewMint(uint256 shares) external view returns (uint256 assets) {
        return _convertToAssets(shares, Math.Rounding.Ceil);
    }

    /// @inheritdoc IVifiUSDC
    function previewWithdraw(uint256) external pure returns (uint256) {
        revert Errors.VUSDC__AsyncRedeemPreview();
    }

    /// @inheritdoc IVifiUSDC
    function previewRedeem(uint256) external pure returns (uint256) {
        revert Errors.VUSDC__AsyncRedeemPreview();
    }

    /// @inheritdoc IVifiUSDC
    function core() external view returns (IViFiCore) {
        return i_core;
    }

    /// @inheritdoc IVifiUSDC
    function usdc() external view returns (address) {
        return address(i_usdc);
    }

    /// @inheritdoc IVifiUSDC
    function owner() external view returns (address) {
        return i_owner;
    }

    /// @inheritdoc IVifiUSDC
    function curator() external view returns (address) {
        return i_curator;
    }

    /// @inheritdoc IVifiUSDC
    function guardian() external view returns (address) {
        return i_guardian;
    }
}
