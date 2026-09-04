// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPSM3} from "@spark/interfaces/IPSM3.sol";
import {Addresses} from "./Addresses.sol";

/// @notice The AYC yield venue: swaps USDC into sUSDS through Sky's PSM3 and back out on
/// demand, and reports what the position is worth in USDC. Knows PSM3 and sUSDS; knows
/// nothing about the protocol's ledgers or buckets, so it can be swapped for Morpho or
/// another AYC later without touching the accounting.
/// @dev The venue is fixed at compile time to Sky/PSM3/sUSDS -- the constructor takes only
/// `core_` -- so, uniquely among this POC's src/ contracts, it reads its addresses
/// straight off `Addresses.sol` rather than taking them as constructor arguments.
contract SusdsAdapter {
    using SafeERC20 for IERC20;

    error NotCore();
    error ZeroCore();

    address public immutable core;

    IERC20 internal constant USDC = IERC20(Addresses.USDC);
    IERC20 internal constant SUSDS = IERC20(Addresses.SUSDS);
    IPSM3 internal constant PSM = IPSM3(Addresses.PSM3);

    modifier onlyCore() {
        if (msg.sender != core) revert NotCore();
        _;
    }

    constructor(address core_) {
        if (core_ == address(0)) revert ZeroCore();
        core = core_;
        USDC.approve(Addresses.PSM3, type(uint256).max);
        SUSDS.approve(Addresses.PSM3, type(uint256).max);
    }

    /// @dev USDC -> sUSDS via `swapExactIn`. `minAmountOut` is the live preview, not zero:
    /// PSM3 is 1:1 and fee-free, so the preview is a genuine zero-slippage floor rather
    /// than a loosened bound, and a floor of zero would accept any execution at all.
    function deposit(uint256 usdcIn) external onlyCore {
        USDC.safeTransferFrom(msg.sender, address(this), usdcIn);
        uint256 minOut = PSM.previewSwapExactIn(Addresses.USDC, Addresses.SUSDS, usdcIn);
        PSM.swapExactIn(Addresses.USDC, Addresses.SUSDS, usdcIn, minOut, address(this), 0);
    }

    /// @dev sUSDS -> exactly `usdcOut`, delivered to `to`, via `swapExactOut`. Exact-out is
    /// the withdrawal primitive: the core must receive precisely the USDC it asked for,
    /// with PSM3's rounding landing on the venue rather than leaving the core a wei short
    /// of paying someone.
    function withdrawExact(uint256 usdcOut, address to) external onlyCore {
        PSM.swapExactOut(Addresses.SUSDS, Addresses.USDC, usdcOut, SUSDS.balanceOf(address(this)), to, 0);
    }

    /// @dev Realizable, not notional: previews the WHOLE held position back through the
    /// venue that would actually pay it, via `previewSwapExactIn`. A notional mark would
    /// price tokens the protocol could not convert. Rounds DOWN because this feeds the
    /// vault's NAV -- an over-report is a share price that pays departing holders with
    /// money that is not there.
    function valuationInUSDC() external view returns (uint256) {
        uint256 bal = SUSDS.balanceOf(address(this));
        if (bal == 0) return 0;
        return PSM.previewSwapExactIn(Addresses.SUSDS, Addresses.USDC, bal);
    }
}
