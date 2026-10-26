// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

interface IBaseAYCAdapter {
    /**
     * @notice Deposits nominal USDC from the bound core into the venue.
     * @dev    Core-only and nonReentrant. Increases basis before external calls. The core checks
     *         its admission cap and reconciles actual deposit friction after this call.
     * @param  usdcIn The nominal deposit [USDC 6d].
     */
    function deposit(uint256 usdcIn) external;

    /**
     * @notice Pays an exact USDC amount from the venue to the named recipient.
     * @dev    Core-only and nonReentrant. Reduces basis in proportion to capped pre-withdrawal
     *         value, rounding basis down. Verifies exact receipt and reads value after withdrawal;
     *         a failed read rolls back the withdrawal. Previews depend on external share prices.
     * @param  usdcOut The exact payment [USDC 6d]; zero preserves basis.
     * @param  to      The payment recipient.
     * @return consumed The positive decrease of admitted value [USDC 6d], including friction.
     */
    function withdrawExact(uint256 usdcOut, address to) external returns (uint256 consumed);

    /**
     * @notice Returns the realizable preview, capped by the admission row's gain ceiling.
     * @dev    External previews are donation-sensitive and can revert. The ceiling bounds that
     *         surface against remaining basis; it does not prove liquidity. Never use this return
     *         as a settlement price or a guarantee that the venue can pay.
     * @return value The capped preview, rounded down [USDC 6d].
     */
    function valuationInUSDC() external view returns (uint256 value);

    /**
     * @notice Returns when the venue's price source was last updated.
     * @dev    Callers compare this Unix timestamp to the admission row's maximum age.
     * @return updatedAt The source update time in Unix seconds.
     */
    function priceUpdatedAt() external view returns (uint256 updatedAt);

    /**
     * @notice Returns whether the withdrawal mechanism settles within the calling transaction.
     * @dev    Admission refuses false. True does not guarantee available withdrawal liquidity.
     * @return synchronous Whether the settlement mechanism is synchronous.
     */
    function isSynchronous() external view returns (bool synchronous);

    /**
     * @notice Returns the dollars the venue can pay out right now, not the venue's value.
     * @dev    A value can exceed what the venue can actually deliver: a lending vault's
     *         `valuationInUSDC` reads the share price, not the idle cash backing it, and an
     *         `swapExactOut`-based venue reads a pool balance that moves independently of
     *         the position's own value. Callers cap a pull by this before asking for it, so
     *         one illiquid venue does not revert an exit that other venues could still cover.
     * @return amount The USDC [6d] the venue would hand over if asked for it this block.
     */
    function withdrawableNow() external view returns (uint256 amount);

    /**
     * @notice Returns the only address permitted to move the position.
     * @return core The constructor-bound core.
     */
    function metaVifi() external view returns (address core);

    /**
     * @notice Returns the constructor-bound deposit and payment token.
     * @return token The USDC token.
     */
    function usdc() external view returns (IERC20 token);

    /**
     * @notice Returns remaining cost basis for cap and gain checks.
     * @dev    Deposits add nominal USDC. Withdrawals remove basis proportionally to capped value.
     *         This is not a preview or a promise of available cash.
     * @return basis Remaining principal [USDC 6d].
     */
    function principal() external view returns (uint256 basis);
}
