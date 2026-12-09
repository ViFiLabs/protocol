// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";

/// @notice Adversarial cash venue that recognises a configured gain inside its withdrawal. The valuation read before
/// the pull does not include it, and the read after the pull does, so the pull pays more than the value the venue
/// reports it consumed by exactly that gain
contract HarvestOnWithdrawAdapter is BaseAYCAdapter {
    /// @dev The USDC the venue recognises inside its next withdrawal, in raw units
    uint256 public hiddenGain;

    constructor(address _metaVifi, address _usdc) BaseAYCAdapter(_metaVifi, _usdc) {}

    function setHiddenGain(uint256 value) external {
        hiddenGain = value;
    }

    function _deploy(uint256) internal override {}

    function _withdraw(uint256 amount, address to) internal override {
        uint256 gain = hiddenGain;
        if (gain != 0) {
            hiddenGain = 0;
            AdapterAssetMock(address(i_usdc)).mint(address(this), gain);
        }
        i_usdc.transfer(to, amount);
    }

    function _withdrawAll(address to) internal override {
        i_usdc.transfer(to, i_usdc.balanceOf(address(this)));
    }

    function isSynchronous() external pure override returns (bool) {
        return true;
    }

    function valuationRoundingBound() external pure override returns (uint256) {
        return 0;
    }

    function priceUpdatedAt() external view override returns (uint256) {
        return block.timestamp;
    }

    function withdrawableNow() external view override returns (uint256) {
        return i_usdc.balanceOf(address(this));
    }

    function _grossValueUSD() internal view override returns (uint256) {
        return i_usdc.balanceOf(address(this));
    }
}
