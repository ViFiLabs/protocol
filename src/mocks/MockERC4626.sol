// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";

/// @notice An unmodified OpenZeppelin ERC-4626 vault over one asset. TESTNET ONLY: Base
/// Sepolia has Morpho Blue but no MetaMorpho factory, so there is no curated vault to rent.
/// @dev `ERC4626Adapter` takes the vault as an argument, so no first-party change was needed.
/// Unlike the mainnet Morpho vault, this one's `maxWithdraw` is honest. It holds no strategy,
/// so its yield is whatever USDC is transferred to it.
contract MockERC4626 is ERC4626 {
    constructor(IERC20 asset_, string memory name_, string memory symbol_) ERC20(name_, symbol_) ERC4626(asset_) {}
}
