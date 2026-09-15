// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @notice What every AYC venue shares: the core gate, the cost basis, the plausibility
/// ceiling, and the USDC-denominated surface the core actually calls. A venue supplies
/// three hooks and nothing else.
/// @dev THE SPLIT IS CORE-FACING VERSUS VENUE-FACING, not "shared code". Everything here
/// speaks USDC, because that is the only asset the core holds and the only one it can be
/// paid in; everything a subclass adds speaks the venue's own asset. `SusdsAdapter` needs
/// its own subclass precisely because sUSDS's asset is USDS rather than USDC, so its hooks
/// carry a PSM3 conversion. A venue whose `asset()` is already USDC is three one-line hooks.
/// @dev The shape is `univifi`'s `BaseAYCAdapter`, adopted rather than lifted. What is
/// deliberately NOT here yet, because one venue cannot exercise it: per-adapter exposure
/// caps, the Curator admission role, haircuts, and `nonReentrant`. Those arrive with the
/// second venue, along with the core-side registry.
abstract contract BaseAYCAdapter {
    using SafeERC20 for IERC20;

    error NotMetaVifi();
    error ZeroMetaVifi();
    error ZeroUsdc();

    /// @notice The only address that may move this venue's money.
    address internal immutable metaVifi;

    /// @notice The plausibility ceiling on a gain, in basis points over the cost basis.
    /// @dev Fixed at construction rather than Curator-settable: this POC has no Curator
    /// role. In `univifi` it is one of several per-source parameters a Curator fixes at
    /// admission, alongside the haircut, the staleness bound and the exposure cap.
    uint256 internal immutable maxGainBps;

    /// @notice Cost basis: every dollar the core deposited, less every dollar it took back,
    /// USDC 6 dp.
    /// @dev Not a valuation, and deliberately not derived from one. It exists so the ceiling
    /// has something to be a ceiling OVER — a plausibility bound needs a reference that does
    /// not come from the venue being bounded.
    uint256 public principal;

    IERC20 public immutable usdc;

    modifier onlyMetaVifi() {
        if (msg.sender != metaVifi) revert NotMetaVifi();
        _;
    }

    /// @dev `usdc_` IS A CONSTRUCTOR ARGUMENT RATHER THAN A COMPILE-TIME CONSTANT, and that is
    /// what lets one adapter bytecode serve Base mainnet and Base Sepolia, whose USDC
    /// deployments differ. The core's own `usdc` is the authority on which one is correct, and
    /// the concrete adapter is where the match is proven: `ERC4626Adapter` refuses a vault
    /// whose `asset()` is not this address. A constant could not switch on `block.chainid`.
    constructor(address metaVifi_, address usdc_, uint256 maxGainBps_) {
        if (metaVifi_ == address(0)) revert ZeroMetaVifi();
        if (usdc_ == address(0)) revert ZeroUsdc();
        metaVifi = metaVifi_;
        usdc = IERC20(usdc_);
        maxGainBps = maxGainBps_;
    }

    /// @notice Takes `usdcIn` from the core and puts it to work in the venue.
    function deposit(uint256 usdcIn) external onlyMetaVifi {
        usdc.safeTransferFrom(msg.sender, address(this), usdcIn);
        _deploy(usdcIn);
        principal += usdcIn;
    }

    /// @notice Delivers exactly `usdcOut` to `to`, out of the venue.
    /// @dev EXACT-OUT IS THE PRIMITIVE, not a convenience. The core must be able to pay a
    /// precise number of dollars — a swap leg, a Yearn `freeFunds` — so the venue's rounding
    /// has to land on the venue rather than leave the core a unit short of paying someone.
    /// It is also why ERC-5115 was declined as this surface: its `redeem` is
    /// exact-shares-in, with no exact-token-out form.
    /// @dev The basis floors at zero rather than underflowing. Withdrawals consume marginally
    /// more of the position than they deliver, so over many round trips the basis drifts
    /// above the true figure — which loosens the ceiling rather than tightening it, and a
    /// loose ceiling refuses nothing honest.
    function withdrawExact(uint256 usdcOut, address to) external onlyMetaVifi {
        _withdraw(usdcOut, to);
        principal = usdcOut > principal ? 0 : principal - usdcOut;
    }

    /// @notice What the position is realizably worth in USDC, 6 dp.
    /// @dev Realizable, not notional: the hook prices the WHOLE held position back through
    /// the venue that would actually pay it, and rounds down. This number is the AYC term of
    /// the core's backing bound, so an over-report is a share price that pays departing
    /// holders with money that is not there.
    /// @dev AND IT DOES NOT TRUST THE VENUE. `_grossValueUSD` is necessarily balance-fed —
    /// the only honest way to price a position is to ask what the venue would pay for the
    /// balance it holds — so anyone may send the venue's token here and inflate it. The
    /// ceiling caps that at the basis plus `maxGainBps`, whatever the balance claims. It
    /// clamps rather than reverts: an honest venue that genuinely earned past the bound
    /// should keep paying out, and under-reporting is conservative in the same direction as
    /// a haircut, while a revert would strand the position.
    function valuationInUSDC() external view returns (uint256) {
        uint256 gross = _grossValueUSD();
        if (gross == 0) return 0;
        uint256 ceiling = principal + (principal * maxGainBps) / 10_000;
        return gross < ceiling ? gross : ceiling;
    }

    /// @notice Whether a withdrawal settles in the same transaction.
    /// @dev Deliberately unimplemented here. Every AYC venue must settle a withdrawal in the
    /// same transaction that asks for it, and forcing
    /// each subclass to answer means a queued-redemption venue is refused at admission
    /// rather than at the first swap that cannot settle. A default of `true` would let a
    /// new venue inherit the claim without anyone deciding it.
    function isSynchronous() external view virtual returns (bool);

    /// @dev Move `usdcAmount`, already held here, into the venue.
    function _deploy(uint256 usdcAmount) internal virtual;

    /// @dev Deliver exactly `usdcAmount` to `to`, out of the venue.
    function _withdraw(uint256 usdcAmount, address to) internal virtual;

    /// @dev The whole held position, priced in USDC 6 dp, rounded down.
    function _grossValueUSD() internal view virtual returns (uint256);
}
