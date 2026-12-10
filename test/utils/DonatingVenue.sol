// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";

/// @notice Test venue that takes a loss and receives a donation inside the same deposit, so its value rises by more
/// than the USDC deposited.
/// @dev The value is the USDC the venue holds, so the loss leaves and the donation arrives within the deposit call.
contract DonatingVenue is BaseAYCAdapter {
    MockUSDC internal immutable usdcToken;
    uint256 public loss;
    uint256 public donation;

    constructor(address _metaVifi, address _usdc) BaseAYCAdapter(_metaVifi, _usdc) {
        usdcToken = MockUSDC(_usdc);
    }

    function set(uint256 _loss, uint256 _donation) external {
        loss = _loss;
        donation = _donation;
    }

    function _deploy(uint256) internal override {
        if (loss != 0) i_usdc.transfer(address(0xdead), loss);
        if (donation != 0) usdcToken.mint(address(this), donation);
    }

    function _withdraw(uint256 amount, address to) internal override {
        i_usdc.transfer(to, amount);
    }

    function _withdrawAll(address to) internal override {
        i_usdc.transfer(to, i_usdc.balanceOf(address(this)));
    }

    function _grossValueUSD() internal view override returns (uint256) {
        return i_usdc.balanceOf(address(this));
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

    function withdrawableNow() external pure override returns (uint256) {
        return type(uint256).max;
    }
}
