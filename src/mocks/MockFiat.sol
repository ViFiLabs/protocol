// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice A plain fiat-leg ERC-20 with an OPEN `mint`. TESTNET ONLY.
/// @dev WHY THIS EXISTS. The real cNGN IS deployed on Base Sepolia, but its mint is gated by a
/// separate admin contract and refuses even the token's own `owner()` (`docs/sepolia-recon.md`
/// §2), and `deal`-style impersonation does not exist off a fork. The POC calls nothing on the
/// fiat leg but ERC-20 members (`balanceOf`, `transfer`, `transferFrom`, `approve`,
/// `decimals`), so a plain ERC-20 is a complete functional substitute for the one thing the
/// real token cannot do there: hand a deployer a balance.
/// @dev `decimals_` MUST MATCH THE TOKEN IT STANDS IN FOR. The fiat leg is scaled by
/// `10 ** (18 - decimals)` in `SSAMMHook.initializePool`, and the real cNGN is 6 dp; a mock at
/// another width silently seeds the stable pool at the wrong price.
contract MockFiat is ERC20 {
    uint8 private immutable _decimals;

    constructor(string memory name_, string memory symbol_, uint8 decimals_) ERC20(name_, symbol_) {
        _decimals = decimals_;
    }

    function decimals() public view override returns (uint8) {
        return _decimals;
    }

    /// @notice Open mint, which is this contract's faucet and the reason it is testnet-only.
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}
