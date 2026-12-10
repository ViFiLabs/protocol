// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";

/// @notice Test token for deposits, donations, and venue losses.
contract AdapterAssetMock is ERC20 {
    constructor() ERC20("Adapter asset", "USDC") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function burn(address from, uint256 amount) external {
        _burn(from, amount);
    }
}

/// @notice Cash venue that exposes the shared adapter accounting without fork dependencies.
contract BaseAYCAdapterHarness is BaseAYCAdapter {
    constructor(address _metaVifi, address _usdc) BaseAYCAdapter(_metaVifi, _usdc) {}

    function _deploy(uint256) internal override {}

    function _withdraw(uint256 amount, address to) internal override {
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

    function _grossValueUSD() internal view override returns (uint256) {
        return i_usdc.balanceOf(address(this));
    }

    function withdrawableNow() external view override returns (uint256) {
        return i_usdc.balanceOf(address(this));
    }
}
