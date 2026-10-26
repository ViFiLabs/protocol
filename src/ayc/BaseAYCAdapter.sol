// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {BaseAYCAdapterStorage} from "src/ayc/BaseAYCAdapterStorage.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice What every AYC venue shares: the core gate, the cost basis, the plausibility
/// ceiling, and the USDC-denominated surface the core actually calls. A venue supplies
/// three hooks and nothing else.
/// @dev THE SPLIT IS CORE-FACING VERSUS VENUE-FACING, not "shared code". Everything here
/// speaks USDC, because that is the only asset the core holds and the only one it can be
/// paid in; everything a subclass adds speaks the venue's own asset. `SusdsAdapter` needs
/// its own subclass precisely because sUSDS's asset is USDS rather than USDC, so its hooks
/// carry a PSM3 conversion. A venue whose `asset()` is already USDC is three one-line hooks.
/// @dev The shape is `univifi`'s `BaseAYCAdapter`, adopted rather than lifted. The adapter
/// now reads the gain ceiling from the core's fixed admission row. The core enforces
/// per-adapter exposure caps and Curator admission; deposits and withdrawals use `nonReentrant`.
abstract contract BaseAYCAdapter is BaseAYCAdapterStorage, ReentrancyGuardTransient {
    using SafeERC20 for IERC20;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Modifiers Definition                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    modifier onlyMetaVifi() {
        _onlyMetaVifi();
        _;
    }

    constructor(address _metaVifi, address _usdc) BaseAYCAdapterStorage(_metaVifi, _usdc) {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     External functions                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IBaseAYCAdapter
    function deposit(uint256 usdcIn) external onlyMetaVifi nonReentrant {
        principal += usdcIn;
        i_usdc.safeTransferFrom(msg.sender, address(this), usdcIn);
        _deploy(usdcIn);
    }

    /// @inheritdoc IBaseAYCAdapter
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
    function withdrawExact(uint256 usdcOut, address to) external onlyMetaVifi nonReentrant returns (uint256 consumed) {
        uint256 value = usdcOut == 0 ? 0 : valuationInUSDC();
        uint256 beforeBalance = i_usdc.balanceOf(to);
        if (usdcOut != 0) {
            principal = usdcOut >= value ? 0 : Math.mulDiv(principal, value - usdcOut, value);
        }
        _withdraw(usdcOut, to);
        // These are post-interaction invariants. Reverting rolls back this venue's whole pull,
        // including its basis write, before the registry tries the next venue.
        uint256 received = i_usdc.balanceOf(to) - beforeBalance;
        require(received == usdcOut, Errors.AYCAdapter__PaymentMismatch(usdcOut, received));
        if (usdcOut != 0) {
            uint256 afterValue = valuationInUSDC();
            consumed = value > afterValue ? value - afterValue : 0;
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Internal helpers                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _onlyMetaVifi() internal view {
        require(msg.sender == i_metaVifi, Errors.AYCAdapter__NotMetaVifi());
    }

    /// @dev Move `usdcAmount`, already held here, into the venue.
    function _deploy(uint256 usdcAmount) internal virtual;
    /// @dev Deliver exactly `usdcAmount` to `to`, out of the venue.
    function _withdraw(uint256 usdcAmount, address to) internal virtual;
    /// @dev The whole held position, priced in USDC 6 dp, rounded down.
    function _grossValueUSD() internal view virtual returns (uint256);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                User facing Getter functions                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IBaseAYCAdapter
    function metaVifi() external view returns (address) {
        return i_metaVifi;
    }

    /// @inheritdoc IBaseAYCAdapter
    function usdc() external view returns (IERC20) {
        return i_usdc;
    }

    /// @inheritdoc IBaseAYCAdapter
    /// @dev Realizable, not notional: the hook prices the WHOLE held position back through
    /// the venue that would actually pay it, and rounds down. This number is the AYC term of
    /// the core's backing bound, so an over-report is a share price that pays departing
    /// holders with money that is not there.
    /// @dev AND IT DOES NOT TRUST THE VENUE. `_grossValueUSD` is necessarily balance-fed —
    /// the only honest way to price a position is to ask what the venue would pay for the
    /// balance it holds — so anyone may send the venue's token here and inflate it. The
    /// ceiling caps that at the basis plus the admission row's `maxGainBps`, whatever the balance claims. It
    /// clamps rather than reverts: an honest venue that genuinely earned past the bound
    /// should keep paying out, and under-reporting is conservative in the same direction as
    /// a haircut, while a revert would strand the position.
    function valuationInUSDC() public view returns (uint256) {
        uint256 gross = _grossValueUSD();
        if (gross == 0 || principal == 0) return 0;
        DataTypes.AdmissionParams memory params = IAYCRegistry(i_metaVifi).admissionParams(address(this));
        uint256 ceiling = principal + Math.mulDiv(principal, params.maxGainBps, 10_000);
        return gross < ceiling ? gross : ceiling;
    }

    /// @inheritdoc IBaseAYCAdapter
    /// @dev Deliberately unimplemented here, same reason as `isSynchronous`: each venue must
    /// identify its own price source, and no default should silently claim that source is fresh.
    function priceUpdatedAt() external view virtual returns (uint256);

    /// @inheritdoc IBaseAYCAdapter
    /// @dev Deliberately unimplemented here. Every AYC venue must settle a withdrawal in the
    /// same transaction that asks for it, and forcing
    /// each subclass to answer means a queued-redemption venue is refused at admission
    /// rather than at the first swap that cannot settle. A default of `true` would let a
    /// new venue inherit the claim without anyone deciding it.
    function isSynchronous() external view virtual returns (bool);

    /// @inheritdoc IBaseAYCAdapter
    /// @dev Deliberately unimplemented here, same reason as `isSynchronous`: value and
    /// liquidity are different questions, and each subclass's underlying venue answers the
    /// liquidity one differently. A default that returned `valuationInUSDC()` would silently
    /// claim every venue can always pay its whole mark, which is exactly the assumption
    /// `AycLib.fund` must not make.
    function withdrawableNow() external view virtual returns (uint256);
}
