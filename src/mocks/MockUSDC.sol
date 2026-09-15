// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice A six-decimal USDC with an open `mint`, so a testnet deployment can fund the float
/// at a realistic size instead of a faucet claim. TESTNET ONLY.
/// @dev WHY IT EXISTS. Circle's faucet caps at 20 USDC, and the genesis provision is drawn from
/// the float, so the pool leg and every dollar figure would be an order of magnitude too small
/// to exercise exits and yield. Minting removes the cap. The decimals match the real token
/// because the entire ledger is denominated in its units.
/// @dev WHAT IT DOES NOT CHANGE. USDC is the escrow asset, never a pool leg: the vpAMM is
/// RT/FT and the ssAMM is FT/rwaFiat, so the PoolManager never holds it and nothing about the
/// pools is affected. The core takes the asset address at construction, and the AYC vault must
/// be built over the same address (`ERC4626Adapter` refuses anything else).
contract MockUSDC is ERC20 {
    constructor() ERC20("Mock USD Coin", "USDC") {}

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}
