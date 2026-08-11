// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";

/// @notice External surface of the immutable ViFi USDC share ledger.
/// @dev Shares use 18 decimals while USDC uses 6 decimals. Live reads use the
/// core's booked 18d NAV. They are non-binding estimates, not settlement
/// prices, redemption quotes, or guarantees of liquidity.
interface IVifiUSDC is IERC20Metadata {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Event Definitions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /**
     * @notice Records USDC deposited and shares minted on the synchronous leg.
     * @param sender The address that supplied the USDC.
     * @param owner  The address that received the shares.
     * @param assets The deposited USDC amount, 6d.
     * @param shares The minted share amount, 18d.
     */
    event Deposit(address indexed sender, address indexed owner, uint256 assets, uint256 shares);

    /**
     * @notice Records a claim of a fulfilled asynchronous redemption request.
     * @param sender     The controller or approved operator that made the claim.
     * @param receiver   The address that received USDC.
     * @param controller The address that owns the request claim.
     * @param assets     The delivered USDC amount, 6d.
     * @param shares     The claimed share amount, 18d.
     */
    event Withdraw(
        address indexed sender, address indexed receiver, address indexed controller, uint256 assets, uint256 shares
    );

    /**
     * @notice Records shares submitted to the asynchronous redemption queue.
     * @dev The controller owns the request. Its price is not fixed here;
     * fulfilment fixes the price for the request epoch.
     * @param controller The address that owns and can claim the request.
     * @param owner      The address whose shares entered escrow.
     * @param requestId  The non-zero epoch index for the request batch.
     * @param sender     The address that submitted the request.
     * @param shares     The escrowed share amount, 18d.
     */
    event RedeemRequest(
        address indexed controller, address indexed owner, uint256 indexed requestId, address sender, uint256 shares
    );

    /**
     * @notice Records an operator approval change made by a controller.
     * @param controller The controller that owns the approval.
     * @param operator   The address whose operator status changed.
     * @param approved   True to approve the operator and false to remove it.
     */
    event OperatorSet(address indexed controller, address indexed operator, bool approved);

    /**
     * @notice Records the one-time fulfilment price and obligation for an epoch.
     * @param epoch      The non-zero request epoch that was fulfilled.
     * @param pE         The fixed USDC-per-share settlement price, 18d WAD.
     * @param obligation The net USDC amount owed to the epoch, 6d.
     */
    event EpochFulfilled(uint64 indexed epoch, uint256 pE, uint256 obligation);

    /**
     * @notice Records USDC committed to an epoch's outstanding obligation.
     * @param epoch  The non-zero request epoch that received funding.
     * @param assets The additional USDC committed to the epoch, 6d.
     */
    event EpochFunded(uint64 indexed epoch, uint256 assets);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Operator model                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /**
     * @notice Approves or removes an operator for the caller as controller.
     * @dev Operator approval is separate from ERC-20 allowance. A later
     * request is owned by its controller, and only that controller or one of
     * its approved operators can act on the claim.
     * @param operator The address whose operator status is set.
     * @param approved True to approve the operator and false to remove it.
     * @return True when the status was set.
     */
    function setOperator(address operator, bool approved) external returns (bool);

    /**
     * @notice Returns whether an address is an approved operator for a controller.
     * @param controller The address that owns the operator approval.
     * @param operator   The address whose status is read.
     * @return status True when the operator is approved.
     */
    function isOperator(address controller, address operator) external view returns (bool status);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 User facing Getter functions              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /**
     * @notice Returns the USDC asset used for vault accounting.
     * @dev The token is fixed at construction and reports 6 decimals. The
     * vault does not custody it outside a transient settlement operation.
     * @return assetTokenAddress The immutable USDC address.
     */
    function asset() external view returns (address assetTokenAddress);

    /**
     * @notice Returns the ERC-20 share token address.
     * @dev This single-token vault is also its own 18d share ledger.
     * @return shareTokenAddress The vault address.
     */
    function share() external view returns (address shareTokenAddress);

    /**
     * @notice Returns the live booked NAV in the asset's 6-decimal unit.
     * @dev Reads `core.nav()` in 18d and floors by 1e12. This is a non-binding
     * estimate. It is not a settlement price or a liquidity guarantee, and
     * integrators must not use it as a redemption quote. Booked NAV can move
     * below par and can include marks affected by live protocol activity.
     * @return totalManagedAssets The current booked NAV, in USDC-6.
     */
    function totalAssets() external view returns (uint256 totalManagedAssets);

    /**
     * @notice Estimates the shares represented by an asset amount at live NAV.
     * @dev Rounds down and does not include fees. Live NAV can change in the
     * same transaction and can include activity-sensitive marks. This is not
     * a redemption, settlement, or execution quote.
     * @param assets A hypothetical USDC amount, 6d.
     * @return shares The estimated share amount, 18d.
     */
    function convertToShares(uint256 assets) external view returns (uint256 shares);

    /**
     * @notice Estimates the assets represented by a share amount at live NAV.
     * @dev Rounds down and does not include fees. Fulfilment prices an async
     * redemption later, so this live estimate is not a redemption, settlement,
     * or execution quote and must not be used as one.
     * @param shares A hypothetical share amount, 18d.
     * @return assets The estimated USDC amount, 6d.
     */
    function convertToAssets(uint256 shares) external view returns (uint256 assets);

    /**
     * @notice Returns the current synchronous deposit limit for a receiver.
     * @dev Returns zero until the later deposit issue adds the asset-moving leg.
     * The receiver is caller-controlled and does not affect this base value.
     * @param receiver The intended share receiver.
     * @return maxAssets The current deposit limit, in USDC-6.
     */
    function maxDeposit(address receiver) external view returns (uint256 maxAssets);

    /**
     * @notice Returns the current synchronous mint limit for a receiver.
     * @dev Returns zero until the later deposit issue adds the asset-moving leg.
     * The receiver is caller-controlled and does not affect this base value.
     * @param receiver The intended share receiver.
     * @return maxShares The current mint limit, in 18d shares.
     */
    function maxMint(address receiver) external view returns (uint256 maxShares);

    /**
     * @notice Returns the currently claimable asset amount for a controller.
     * @dev Returns zero until later issues add requests, fulfilment, and claims.
     * The controller owns the future request claim.
     * @param controller The controller whose claim limit is read.
     * @return maxAssets The current claim limit, in USDC-6.
     */
    function maxWithdraw(address controller) external view returns (uint256 maxAssets);

    /**
     * @notice Returns the currently claimable share amount for a controller.
     * @dev Returns zero until later issues add requests, fulfilment, and claims.
     * The controller owns the future request claim.
     * @param controller The controller whose claim limit is read.
     * @return maxShares The current claim limit, in 18d shares.
     */
    function maxRedeem(address controller) external view returns (uint256 maxShares);

    /**
     * @notice Quotes shares for a synchronous asset deposit at live NAV.
     * @dev Rounds shares down and ignores the zero `maxDeposit` base limit.
     * Fees are frozen at zero for the MVP. Booked NAV can change before
     * execution and can include activity-sensitive marks. This preview is not
     * a redemption or settlement quote and must not be used as one.
     * @param assets A hypothetical USDC deposit amount, 6d.
     * @return shares The estimated shares minted, 18d.
     */
    function previewDeposit(uint256 assets) external view returns (uint256 shares);

    /**
     * @notice Quotes assets for a synchronous exact-share mint at live NAV.
     * @dev Rounds assets up and ignores the zero `maxMint` base limit. Fees are
     * frozen at zero for the MVP. Booked NAV can change before execution and
     * can include activity-sensitive marks. This preview is not a redemption
     * or settlement quote and must not be used as one.
     * @param shares A hypothetical exact share amount, 18d.
     * @return assets The estimated required USDC amount, 6d.
     */
    function previewMint(uint256 shares) external view returns (uint256 assets);

    /**
     * @notice Rejects a synchronous quote for the asynchronous withdrawal leg.
     * @dev Always reverts. The asset price is fixed only when an epoch is
     * fulfilled, so a live preview would not be a valid redemption quote.
     * @param assets The hypothetical exact USDC claim amount, 6d.
     * @return shares This function never returns.
     */
    function previewWithdraw(uint256 assets) external view returns (uint256 shares);

    /**
     * @notice Rejects a synchronous quote for the asynchronous redemption leg.
     * @dev Always reverts. The asset price is fixed only when an epoch is
     * fulfilled, so a live preview would not be a valid redemption quote.
     * @param shares The hypothetical exact share claim amount, 18d.
     * @return assets This function never returns.
     */
    function previewRedeem(uint256 shares) external view returns (uint256 assets);

    /**
     * @notice Returns the core that supplies booked NAV and later settlement.
     * @dev Fixed at construction. Its live NAV read is an external trust
     * boundary and a failed core read is propagated to the caller.
     * @return The immutable ViFiCore binding.
     */
    function core() external view returns (IViFiCore);

    /**
     * @notice Returns the immutable USDC boundary asset.
     * @dev This is the protocol-named alias of `asset()` and reports the same
     * 6-decimal token address.
     * @return The immutable USDC address.
     */
    function usdc() external view returns (address);

    /**
     * @notice Returns the immutable DAO owner role.
     * @dev Fixed at construction. Fee powers land in a later issue.
     * @return The owner role address.
     */
    function owner() external view returns (address);

    /**
     * @notice Returns the immutable curator role.
     * @dev Fixed at construction. Epoch parameter powers land in a later issue.
     * @return The curator role address.
     */
    function curator() external view returns (address);

    /**
     * @notice Returns the immutable guardian role.
     * @dev Fixed at construction. Protocol pause behavior lands in a later issue.
     * @return The guardian role address.
     */
    function guardian() external view returns (address);
}
