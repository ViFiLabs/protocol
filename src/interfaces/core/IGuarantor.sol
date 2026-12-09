// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for the Guarantor book on the core: deposits into a currency's ssAMM, exits, and sweeps
/// @dev Every function here admits only VifiKeeper, which names its own caller as owner; Guarantors and
/// integrators call VifiKeeper, not the core
interface IGuarantor {
    /// @notice Emitted when a currency's ssAMM is swept of value that no live or pending share owns
    /// @dev Two sources share the event. Tokens and ERC-6909 claims sent straight to the hook are swept
    /// whenever they exist. The reserves themselves are swept only once the locked minimum-liquidity row is
    /// their sole owner, after the last Guarantor has left, and that sweep also resets the row so the pool
    /// reopens empty
    /// @param ccy The currency whose ssAMM was swept
    /// @param ftToZF The FT credited to the core's parked FT book, WAD
    /// @param fiatToIssuer The rwaFiat paid to the currency's Issuer, in the token's own decimals
    event ssAMMSwept(bytes32 indexed ccy, uint256 ftToZF, uint256 fiatToIssuer);

    /// @notice Emitted when a Guarantor's share balance in a currency's ssAMM changes: on a deposit, which
    /// includes the Issuer's genesis seed, on a payout of pending shares, and on a claim of a terminated book
    /// @dev The sign of sharesDelta gives the direction: positive for a deposit, negative for a payout or a
    /// claim. The two legs are unsigned and are the amounts that moved between the book and the owner: paid in
    /// on a deposit, paid out on a payout or a claim. A claim burns active and pending shares together and
    /// reports their sum. Moving shares from active to pending emits CooldownInitiated, not this event
    /// @param ccy The currency whose ssAMM holds the shares
    /// @param owner The Guarantor whose shares changed
    /// @param sharesDelta The change in the owner's shares, signed, 18d
    /// @param ftAmount The FT leg moved, WAD
    /// @param fiatAmount The rwaFiat leg moved, in the token's own decimals
    event LiquidityModified(
        bytes32 indexed ccy, address indexed owner, int256 sharesDelta, uint256 ftAmount, uint256 fiatAmount
    );

    /// @notice Emitted when a Guarantor starts an exit: shares leave the active book and become withdrawable
    /// at unlockAt
    /// @dev The shares stop earning rent at once and keep their slice of the reserves until they are paid. A
    /// second request adds to the pending balance and restarts the lock for all of it, so unlockAt covers every
    /// pending share the owner has, not only the shares of this event
    /// @param ccy The currency whose ssAMM holds the shares
    /// @param owner The Guarantor leaving
    /// @param shares The active shares moved to pending by this request, 18d
    /// @param unlockAt The first timestamp removeLiquidity pays the owner's pending shares
    event CooldownInitiated(bytes32 indexed ccy, address indexed owner, uint256 shares, uint256 unlockAt);

    /// @notice Deposits both legs into id's ssAMM for shares credited to owner
    /// @dev Reverts for a terminated currency. The core has no pause gate on it: VifiKeeper refuses a user deposit
    /// while the protocol or id is paused, and the genesis deposit is not refused. The first deposit a pool takes,
    /// the Issuer's seed, fixes the pool's genesis D for the theta reading; no later deposit changes it, and a
    /// deposit raises theta
    /// @param id The currency whose ssAMM receives the deposit
    /// @param owner The account the shares are credited to
    /// @param ftAmount The FT leg, WAD
    /// @param fiatAmount The rwaFiat leg, in the token's own decimals
    /// @param minShares The fewest shares the deposit may mint
    /// @return shares The shares minted to owner
    function addLiquidity(bytes32 id, address owner, uint256 ftAmount, uint256 fiatAmount, uint256 minShares)
        external
        returns (uint256 shares);

    /// @notice Starts owner's exit: settles their rent and moves shares to pending, which starts the cooldown
    /// @dev No lifecycle gate. The core has no pause gate on it: VifiKeeper refuses it while the protocol or id
    /// is paused
    /// @param id The currency whose ssAMM the shares are in
    /// @param owner The Guarantor leaving
    /// @param shares The active shares to move to pending
    /// @return unlockAt The first timestamp removeLiquidity pays them
    function requestRemoveLiquidity(bytes32 id, address owner, uint256 shares) external returns (uint256 unlockAt);

    /// @notice Pays owner their pro-rata share of both ssAMM reserves for their pending shares, once the
    /// cooldown has run
    /// @dev The hook pays owner directly. No lifecycle gate. The core has no pause gate on it: VifiKeeper refuses
    /// it while the protocol or id is paused. The payout lowers the pool's invariant, and so theta, by the share
    /// it takes. A withdrawal that takes theta below its floor is allowed: the
    /// breach clock starts, and a deposit that lifts theta back above the floor inside the grace window stops
    /// the close from falling due. A leg whose token refuses the transfer, a frozen rwaFiat for instance, does not
    /// revert the exit: the shares are burned, the other leg is paid, and the refused leg is held for owner
    /// outside the reserves until VifiKeeper.claimEscrow pays it. The floors apply to owner's whole slice, paid
    /// or held
    /// @param id The currency whose ssAMM the shares are in
    /// @param owner The Guarantor being paid
    /// @param minFt The least FT the payout may carry, WAD
    /// @param minFiat The least rwaFiat the payout may carry, in the token's own decimals
    /// @return ftOut The FT paid now, WAD; zero if it was held back
    /// @return fiatOut The rwaFiat paid now, in the token's own decimals; zero if it was held back
    function removeLiquidity(bytes32 id, address owner, uint256 minFt, uint256 minFiat)
        external
        returns (uint256 ftOut, uint256 fiatOut);

    /// @notice Pays owner their pro-rata share of both reserves of a terminated currency's ssAMM, for all their
    /// shares, active and pending, with no cooldown
    /// @dev Reverts on a live currency, where it would bypass the cooldown. The core has no pause gate on it:
    /// VifiKeeper refuses it while the protocol or id is paused. A leg whose token refuses the transfer is held
    /// for owner as in removeLiquidity, and the claim still burns every share
    /// @param id The terminated currency
    /// @param owner The Guarantor being paid
    /// @return ftOut The FT paid now, WAD; zero if it was held back
    /// @return fiatOut The rwaFiat paid now, in the token's own decimals; zero if it was held back
    function claimBook(bytes32 id, address owner) external returns (uint256 ftOut, uint256 fiatOut);

    /// @notice Sweeps id's ssAMM of the value no Guarantor share owns: the FT goes to the core's parked FT book
    /// and the rwaFiat to the Issuer
    /// @dev Permissionless through VifiKeeper. The core has no pause gate on it: VifiKeeper refuses it while the
    /// protocol or id is paused. When only the locked minimum-liquidity shares are left, the pool's reserves
    /// are paid out with the rest and the pool reads empty, so theta reads zero and the breach clock starts
    /// @param id The currency whose ssAMM is swept
    /// @return ftToZF The FT credited to the parked FT book, WAD
    /// @return fiatToIssuer The rwaFiat paid to the Issuer, in the token's own decimals
    function sweepssAMM(bytes32 id) external returns (uint256 ftToZF, uint256 fiatToIssuer);
}
