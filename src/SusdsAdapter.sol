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

    /// @notice The plausibility ceiling on a gain, in basis points over the cost basis.
    /// @dev Fixed at construction rather than Curator-settable: this POC has no Curator
    /// role, and `univifi`'s `BaseAYCAdapter` — where the production shape of this lives —
    /// makes it one of several per-source parameters a Curator fixes at admission.
    uint256 public immutable maxGainBps;

    /// @notice Cost basis: every dollar deposited, less every dollar redeemed, USDC 6 dp.
    /// @dev Not a valuation. It exists so the ceiling below has something to be a ceiling
    /// OVER — a plausibility bound needs a plausible reference, and the only one that does
    /// not come from the venue itself is what the core actually put in.
    uint256 public principal;

    IERC20 internal constant USDC = IERC20(Addresses.USDC);
    IERC20 internal constant SUSDS = IERC20(Addresses.SUSDS);
    IPSM3 internal constant PSM = IPSM3(Addresses.PSM3);

    modifier onlyCore() {
        if (msg.sender != core) revert NotCore();
        _;
    }

    constructor(address core_, uint256 maxGainBps_) {
        if (core_ == address(0)) revert ZeroCore();
        core = core_;
        maxGainBps = maxGainBps_;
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
        principal += usdcIn;
    }

    /// @dev sUSDS -> exactly `usdcOut`, delivered to `to`, via `swapExactOut`. Exact-out is
    /// the withdrawal primitive: the core must receive precisely the USDC it asked for,
    /// with PSM3's rounding landing on the venue rather than leaving the core a wei short
    /// of paying someone.
    function withdrawExact(uint256 usdcOut, address to) external onlyCore {
        PSM.swapExactOut(Addresses.SUSDS, Addresses.USDC, usdcOut, SUSDS.balanceOf(address(this)), to, 0);
        principal = usdcOut > principal ? 0 : principal - usdcOut;
    }

    /// @notice Whether a withdrawal settles in the same transaction.
    /// @dev D24 requires it of every venue, and this makes the requirement QUERYABLE rather
    /// than assumed: PSM3 swaps atomically, so this is true, and a queued-redemption venue
    /// would answer false and be refusable at admission instead of at the first swap that
    /// could not settle.
    function isSynchronous() external pure returns (bool) {
        return true;
    }

    /// @dev Realizable, not notional: previews the WHOLE held position back through the
    /// venue that would actually pay it, via `previewSwapExactIn`. A notional mark would
    /// price tokens the protocol could not convert. Rounds DOWN because this feeds the
    /// vault's NAV -- an over-report is a share price that pays departing holders with
    /// money that is not there.
    /// @dev AND IT DOES NOT TRUST THE VENUE. The preview above is the venue's own claim
    /// about what it would pay, and nothing else here checks it. A venue that misreported
    /// high -- compromised, misconfigured, or simply wrong -- would inflate this number,
    /// and this number is the AYC term of the vault's backing bound, so the share price
    /// would inflate with it. The ceiling bounds that: a gain may not exceed `maxGainBps`
    /// over what the core actually deposited. The shape is `univifi`'s `BaseAYCAdapter`,
    /// where it is one of the per-source parameters a Curator fixes at admission.
    /// @dev The ceiling clamps rather than reverts. An honest venue that genuinely earned
    /// past the bound should keep paying out; under-reporting it is conservative in the
    /// same direction as the haircut, while a revert would strand the position.
    function valuationInUSDC() external view returns (uint256) {
        uint256 bal = SUSDS.balanceOf(address(this));
        if (bal == 0) return 0;
        uint256 gross = PSM.previewSwapExactIn(Addresses.SUSDS, Addresses.USDC, bal);
        uint256 ceiling = principal + (principal * maxGainBps) / 10_000;
        return gross < ceiling ? gross : ceiling;
    }
}
