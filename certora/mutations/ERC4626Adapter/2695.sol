/* ── MUTATION ERC4626Adapter #2695 ──────────────────────────────
 * @desc:   a pull asks the venue for half the amount and no longer checks the payment, so the position keeps value the core was owed.
 * @rules:  hlAyAPullOfTheValuationLeavesSharesWorthAtMostTheValueAboveIt
 * @conf:   certora/confs/ayc/ERC4626Adapter/issue_restatements.conf
 * @target: src/ayc/BaseAYCAdapter.sol
 * @regions: 2 (two-edit: the pull halved and the payment check deleted; no single edit breaks the rule)
 * Was:     (withdrawExact, :65) _withdraw(usdcOut, to); | (:69) require(received == usdcOut, Errors.AYCAdapter__PaymentMismatch(usdcOut, received));
 * Now:     (:65) _withdraw(usdcOut / 2, to); | (:69) (the line deleted)
 * ────────────────────────────────────────────────────────────────────*/
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {BaseAYCAdapterStorage} from "src/ayc/BaseAYCAdapterStorage.sol";
import {IBaseAYCAdapter, AYC_DEPOSIT_FRICTION_MAX, AYC_WITHDRAW_FRICTION_MAX} from "src/interfaces/IBaseAYCAdapter.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The base of every AYC venue adapter: the core-only gate, the cost basis, the capped valuation and
/// the USDC functions the core calls
/// @dev Everything here is in USDC. A venue implements _deploy, _withdraw, _withdrawAll and _grossValueUSD,
/// converting to its own asset inside them, plus the three venue views. The core enforces admission and
/// exposure caps
abstract contract BaseAYCAdapter is BaseAYCAdapterStorage, ReentrancyGuardTransient {
    using SafeERC20 for IERC20;

    /// @dev The most value a deposit may credit below the USDC it sends, in raw USDC units
    uint256 internal constant DEPOSIT_FRICTION_MAX = AYC_DEPOSIT_FRICTION_MAX;

    /// @dev The most value a withdrawal may consume above the USDC it pays, in raw USDC units
    uint256 internal constant WITHDRAW_FRICTION_MAX = AYC_WITHDRAW_FRICTION_MAX;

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
    /// @dev The credit is read from the uncapped venue value, not from the capped valuation
    function deposit(uint256 usdcIn) external onlyMetaVifi nonReentrant {
        uint256 grossBefore = _grossValueUSD();
        principal += usdcIn;
        i_usdc.safeTransferFrom(msg.sender, address(this), usdcIn);
        _deploy(usdcIn);
        uint256 grossAfter = _grossValueUSD();
        uint256 friction = grossAfter >= grossBefore
            ? usdcIn - Math.min(grossAfter - grossBefore, usdcIn)
            : usdcIn + (grossBefore - grossAfter);
        if (friction > DEPOSIT_FRICTION_MAX) revert Errors.AYCAdapter__DepositFrictionExceeded(usdcIn, friction);
    }

    /// @inheritdoc IBaseAYCAdapter
    /// @dev Exact-out, so the venue's rounding lands on the venue and the core is never a unit short
    function withdrawExact(uint256 usdcOut, address to) external onlyMetaVifi nonReentrant returns (uint256 consumed) {
        uint256 value = usdcOut == 0 ? 0 : valuationInUSDC();
        uint256 beforeBalance = i_usdc.balanceOf(to);
        if (usdcOut != 0) {
            principal = usdcOut >= value ? 0 : Math.mulDiv(principal, value - usdcOut, value);
        }
        _withdraw(usdcOut / 2, to); // MUTATION: a pull asks the venue for half, its payment check deleted
        // Checked after the interaction. A revert undoes this venue's whole pull, basis cut included,
        // and the core then empties the venue in one full pull or moves to its next venue.
        uint256 received = i_usdc.balanceOf(to) - beforeBalance;
        if (usdcOut != 0) {
            uint256 afterValue = valuationInUSDC();
            consumed = value > afterValue ? value - afterValue : 0;
            if (consumed > usdcOut && consumed - usdcOut > WITHDRAW_FRICTION_MAX) {
                revert Errors.AYCAdapter__WithdrawFrictionExceeded(usdcOut, consumed);
            }
        }
    }

    /// @inheritdoc IBaseAYCAdapter
    /// @dev The payment is the recipient's balance change, not what the venue reports
    function sweep(address to) external onlyMetaVifi nonReentrant returns (uint256 paid) {
        require(principal == 0, Errors.AYCAdapter__SweepWithBasis(principal));
        uint256 beforeBalance = i_usdc.balanceOf(to);
        _withdrawAll(to);
        paid = i_usdc.balanceOf(to) - beforeBalance;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Internal helpers                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _onlyMetaVifi() internal view {
        require(msg.sender == i_metaVifi, Errors.AYCAdapter__NotMetaVifi());
    }

    /// @dev Moves usdcAmount, already held here, into the venue
    function _deploy(uint256 usdcAmount) internal virtual;
    /// @dev Pays exactly usdcAmount out of the venue to to
    function _withdraw(uint256 usdcAmount, address to) internal virtual;
    /// @dev Pays the whole position out of the venue to to, in USDC, and does nothing when the venue holds none
    /// or only a balance worth no raw USDC unit
    function _withdrawAll(address to) internal virtual;
    /// @dev The whole position's value, in USDC 6 dp, rounded down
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
    /// @dev Clamps to the ceiling rather than reverting, so a venue that earned past it keeps paying out
    function valuationInUSDC() public view returns (uint256) {
        uint256 gross = _grossValueUSD();
        if (gross == 0 || principal == 0) return 0;
        uint256 ceiling =
            principal + Math.mulDiv(principal, IAYCRegistry(i_metaVifi).gainCeilingBps(address(this)), 10_000);
        return gross < ceiling ? gross : ceiling;
    }

    /// @inheritdoc IBaseAYCAdapter
    /// @dev No default: each venue must name its own price source
    function priceUpdatedAt() external view virtual returns (uint256);

    /// @inheritdoc IBaseAYCAdapter
    /// @dev No default: each venue must answer, so a queued-withdrawal venue is refused at admission
    function isSynchronous() external view virtual returns (bool);

    /// @inheritdoc IBaseAYCAdapter
    /// @dev No default: liquidity is not value, and each venue measures it differently
    function withdrawableNow() external view virtual returns (uint256);
}
