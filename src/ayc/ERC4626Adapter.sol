// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {IBaseAYCAdapter, AYC_ROUNDING_UNIT} from "src/interfaces/IBaseAYCAdapter.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice An AYC venue adapter for an ERC-4626 vault whose asset is USDC and that takes deposits at par: a share
/// unit worth at most one raw USDC, no deposit or withdrawal fee, and total assets far above the exposure cap
/// @dev The vault is a constructor argument, checked to hold USDC. The default venue is Morpho's Steakhouse
/// Prime USDC. The deploy script refuses a vault whose share unit is worth more
/// than one raw USDC, and a deposit that the vault credits more than two raw units short reverts
contract ERC4626Adapter is BaseAYCAdapter {
    using SafeERC20 for IERC20;

    IERC4626 public immutable vault;

    constructor(address _metaVifi, address _usdc, address _vault) BaseAYCAdapter(_metaVifi, _usdc) {
        address a = IERC4626(_vault).asset();
        if (a != _usdc) revert Errors.ERC4626Adapter__AssetMismatch(_usdc, a);
        vault = IERC4626(_vault);
        i_usdc.forceApprove(_vault, type(uint256).max);
    }

    /// @inheritdoc IBaseAYCAdapter
    /// @dev An ERC-4626 withdraw settles in the calling transaction, but a lending vault can only pay what
    /// its markets have not lent out
    function isSynchronous() external pure override returns (bool) {
        return true;
    }

    /// @inheritdoc IBaseAYCAdapter
    function valuationRoundingBound() external pure override returns (uint256) {
        return AYC_ROUNDING_UNIT;
    }

    /// @inheritdoc IBaseAYCAdapter
    /// @dev Its price is the vault share price and has no outside source to become stale.
    function priceUpdatedAt() external view override returns (uint256) {
        return block.timestamp;
    }

    /// @inheritdoc IBaseAYCAdapter
    /// @dev The vault's maxWithdraw. Morpho Vaults V2, the default venue, reports zero there while
    /// withdrawals still succeed, so zero here does not mean the vault cannot pay
    function withdrawableNow() external view override returns (uint256) {
        return vault.maxWithdraw(address(this));
    }

    function _deploy(uint256 usdcAmount) internal override {
        vault.deposit(usdcAmount, address(this));
    }

    /// @dev withdraw, not redeem: the core asks for exact dollars, so the vault's rounding lands on the shares
    /// burned rather than on the payment
    function _withdraw(uint256 usdcAmount, address to) internal override {
        vault.withdraw(usdcAmount, to, address(this));
    }

    /// @dev redeem of every share the adapter holds. A balance worth no raw USDC unit stays in the vault, since a
    /// vault may refuse a redemption that pays nothing
    function _withdrawAll(address to) internal override {
        uint256 shares = vault.balanceOf(address(this));
        if (shares == 0 || vault.previewRedeem(shares) == 0) return;
        vault.redeem(shares, to, address(this));
    }

    /// @dev previewRedeem over the whole share balance, rounded down by the vault. This is the value at the
    /// share price, not what the vault has free to pay; the exposure caps set at admission bound the gap
    function _grossValueUSD() internal view override returns (uint256) {
        uint256 shares = vault.balanceOf(address(this));
        if (shares == 0) return 0;
        return vault.previewRedeem(shares);
    }
}
