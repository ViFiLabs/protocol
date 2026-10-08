// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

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

    /// @notice Remaining cost basis, USDC 6 dp. Deposits add their nominal amount.
    /// @dev A withdrawal removes the same fraction of basis as of the admitted value.
    /// The admitted value is capped BEFORE this calculation. An uncapped venue value must
    /// never determine the basis: a donation could then preserve an unlimited gain allowance.
    uint256 public principal;

    IERC20 public immutable usdc;

    modifier onlyMetaVifi() {
        if (msg.sender != metaVifi) revert NotMetaVifi();
        _;
    }

    /// @dev An argument rather than a constant, so one adapter bytecode serves Base mainnet and
    /// Base Sepolia, whose USDC deployments differ. `ERC4626Adapter` proves it matches the vault.
    constructor(address metaVifi_, address usdc_, uint256 maxGainBps_) {
        if (metaVifi_ == address(0)) revert ZeroMetaVifi();
        if (usdc_ == address(0)) revert ZeroUsdc();
        metaVifi = metaVifi_;
        usdc = IERC20(usdc_);
        maxGainBps = maxGainBps_;
    }

    /// @notice Takes `usdcIn` from the core and puts it to work in the venue.
    function deposit(uint256 usdcIn) external onlyMetaVifi {
        principal += usdcIn;
        usdc.safeTransferFrom(msg.sender, address(this), usdcIn);
        _deploy(usdcIn);
    }

    /// @notice Delivers exactly `usdcOut` to `to`, out of the venue.
    /// @dev EXACT-OUT IS THE PRIMITIVE, not a convenience. The core must be able to pay a
    /// precise number of dollars — a swap leg, a Yearn `freeFunds` — so the venue's rounding
    /// has to land on the venue rather than leave the core a unit short of paying someone.
    /// It is also why ERC-5115 was declined as this surface: its `redeem` is
    /// exact-shares-in, with no exact-token-out form.
    /// @dev Reduce basis in proportion to the admitted value withdrawn (#257). Subtracting
    /// the nominal payout from basis would also remove the gain allowance on that payout,
    /// and hide real remaining yield. With V <= P * (1 + g), this uses
    /// P' = floor(P * (V - payout) / V). For a payout below V, the ceiling falls by at least
    /// the payout; a donation cannot renew its allowance through repeated withdrawals. Rounding down
    /// can hide less than one basis unit and its gain allowance. A payout at or above V
    /// consumes the whole basis, including when donated assets can pay more than the cap.
    /// A zero payout leaves basis unchanged.
    function withdrawExact(uint256 usdcOut, address to) external onlyMetaVifi {
        if (usdcOut != 0) {
            uint256 value = valuationInUSDC();
            principal = usdcOut >= value ? 0 : Math.mulDiv(principal, value - usdcOut, value);
        }
        _withdraw(usdcOut, to);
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
    function valuationInUSDC() public view returns (uint256) {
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
