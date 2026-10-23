// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice A six-decimal USDC with an open `mint`, so a testnet deployment can fund the float
/// at the mainnet-sized provision. TESTNET ONLY.
/// @dev WHY IT EXISTS. The genesis provision is drawn from the float and the Issuer's USDC stake,
/// and the testnet float must carry the same figure as mainnet for every dollar figure to stay
/// comparable. An open mint
/// removes the funding constraint. The decimals match the real token because the entire ledger is
/// denominated in its units.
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
