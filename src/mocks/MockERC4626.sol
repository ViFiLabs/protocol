// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";

/// @notice An unmodified OpenZeppelin ERC-4626 vault over one asset. TESTNET ONLY.
/// @dev WHY THIS EXISTS. `ERC4626Adapter` was built for exactly this case: its own header says
/// one adapter type serves any vault whose `asset()` is the escrow asset, so a testnet venue is
/// a constructor argument rather than new code. Base Sepolia has Morpho Blue but no MetaMorpho
/// factory, so there is no curated vault to rent (`docs/sepolia-recon.md` §4).
/// @dev THE ONE BEHAVIOURAL DIFFERENCE FROM THE MAINNET VENUE FAVOURS THE TESTNET. Morpho
/// Vaults V2 returns `maxWithdraw`/`maxRedeem` of 0 while `withdraw` succeeds, which makes its
/// liquidity bound unobservable (`ERC4626Adapter.withdrawableNow`). This vault is conformant,
/// so `maxWithdraw` is honest there. It has no strategy, so its yield is whatever USDC someone
/// donates to it, which is enough to drive `markYield` and the `maxGainBps` ceiling.
contract MockERC4626 is ERC4626 {
    constructor(IERC20 asset_, string memory name_, string memory symbol_) ERC20(name_, symbol_) ERC4626(asset_) {}
}
