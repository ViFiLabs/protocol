// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPSM3} from "@spark/interfaces/IPSM3.sol";
import {BaseAYCAdapter} from "./BaseAYCAdapter.sol";
import {Addresses} from "./Addresses.sol";

/// @notice The sUSDS venue: USDC in and out through Sky's PSM3, with the position held as
/// sUSDS. Three hooks against `BaseAYCAdapter`, which carries the core gate, the cost basis,
/// the plausibility ceiling and the USDC surface the core calls.
/// @dev THIS NEEDS ITS OWN SUBCLASS FOR ONE REASON: sUSDS's asset is USDS, not USDC. A venue
/// whose `asset()` is already the escrow asset is a plain ERC-4626 adapter — one contract
/// type covering every such vault, parameterized by the vault address. The PSM3 conversion
/// below is the entire difference, and it is why this venue is bespoke while Morpho, Yearn
/// and Euler would not be.
/// @dev The venue is fixed at compile time, so — uniquely among this POC's `src/` contracts
/// — it reads its addresses off `Addresses.sol` rather than taking them as constructor
/// arguments. A contract named `SusdsAdapter` whose venue is configurable is a
/// misconfiguration surface with no use: swapping venues means writing a new adapter.
contract SusdsAdapter is BaseAYCAdapter {
    IERC20 internal constant SUSDS = IERC20(Addresses.SUSDS);
    IPSM3 internal constant PSM = IPSM3(Addresses.PSM3);

    constructor(address core_, uint256 maxGainBps_) BaseAYCAdapter(core_, maxGainBps_) {
        USDC.approve(Addresses.PSM3, type(uint256).max);
        SUSDS.approve(Addresses.PSM3, type(uint256).max);
    }

    /// @dev PSM3 swaps atomically, so a withdrawal settles in the transaction that asks for
    /// it. Unlike a lending vault, there is no borrowed-out liquidity that could make a
    /// nominally synchronous venue fail to pay on the day it matters.
    function isSynchronous() external pure override returns (bool) {
        return true;
    }

    /// @dev `minAmountOut` is the live preview, not zero: PSM3 is 1:1 and fee-free, so the
    /// preview is a genuine zero-slippage floor rather than a loosened bound, and a floor of
    /// zero would accept any execution at all.
    function _deploy(uint256 usdcAmount) internal override {
        uint256 minOut = PSM.previewSwapExactIn(Addresses.USDC, Addresses.SUSDS, usdcAmount);
        PSM.swapExactIn(Addresses.USDC, Addresses.SUSDS, usdcAmount, minOut, address(this), 0);
    }

    /// @dev `swapExactOut`, so the core receives precisely what it asked for and PSM3's
    /// rounding lands on the position rather than on the payment.
    function _withdraw(uint256 usdcAmount, address to) internal override {
        PSM.swapExactOut(Addresses.SUSDS, Addresses.USDC, usdcAmount, SUSDS.balanceOf(address(this)), to, 0);
    }

    /// @dev The whole sUSDS balance previewed back to USDC — what the venue would actually
    /// pay, not a notional mark on tokens the protocol could not convert. PSM3 rounds the
    /// preview down.
    function _grossValueUSD() internal view override returns (uint256) {
        uint256 bal = SUSDS.balanceOf(address(this));
        if (bal == 0) return 0;
        return PSM.previewSwapExactIn(Addresses.SUSDS, Addresses.USDC, bal);
    }
}
