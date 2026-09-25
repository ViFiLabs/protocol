// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice A plain fiat-leg ERC-20 with an open `mint`. TESTNET ONLY: the real cNGN exists on
/// Base Sepolia but its mint is permissioned and refuses even the token's own `owner()`.
/// @dev `decimals_` must match the token it stands in for: the fiat leg is scaled by
/// `10 ** (18 - decimals)` in `ssAMMHook`, so a mock at the wrong width seeds the stable pool
/// at the wrong price. The protocol touches no cNGN-specific member, only ERC-20 ones.
contract MockFiat is ERC20 {
    uint8 private immutable _decimals;

    constructor(string memory name_, string memory symbol_, uint8 decimals_) ERC20(name_, symbol_) {
        _decimals = decimals_;
    }

    function decimals() public view override returns (uint8) {
        return _decimals;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}
