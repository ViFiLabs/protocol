// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @dev The state of ssAMMHook, after the PoolKey that BaseCustomAccounting holds in slots 0 to 2. It lives in each
/// proxy and every later logic reads it, so new variables go at the end and none is reordered or removed. An upgrade
/// calls nothing on a proxy, so a later logic must read zero as a valid value of each new variable
abstract contract ssAMMHookStorage {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Storage Variables                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev 10 ** (18 - decimals) for each leg, frozen at the pool's initialization. At most 1e18, so both fit
    /// uint64.
    uint64 internal wadScale0;
    uint64 internal wadScale1;

    /// @notice Returns the pool's amplification, set by initialize
    uint64 public amplification;
    /// @notice Returns how long, in seconds, a Guarantor's shares stay in the pool after they ask to withdraw
    uint64 public commitmentLock;

    /// @dev Both legs in token units, never WAD: the FT is 18 dp and the fiat leg may be 6. Packed into
    /// one slot; a write that would exceed uint128 reverts rather than truncating the ledger.
    uint128 internal reserve0;
    uint128 internal reserve1;

    /// @notice Active shares in total, including the locked SSAMM_MINIMUM_LIQUIDITY row; pending shares
    /// are not counted
    uint256 public totalShares;

    /// @notice Each account's active shares
    mapping(address => uint256) public shares;

    /// @notice The currency whose pool this is, zero until bindCurrency writes it, during createCurrency
    bytes32 public currencyId;

    /// @notice Each holder's rent debt, and the rent earned but not yet paid, both in WAD dollars, the
    /// unit of the core's rent accumulator. Converted to USDC once, at payout
    /// @dev The rent checkpoint runs wherever an active share balance moves: _mint, requestRemoveLiquidity
    /// and claimBook. Any new path that moves active shares must checkpoint first, or it reprices rent
    /// already earned.
    /// @dev Earned rent is moved to pending, not dropped, when the debt re-bases, so a Guarantor who burns
    /// their whole position through claimBook can still collect it.
    mapping(address => uint256) public rentDebtOf;
    mapping(address => uint256) public rentPendingOf;

    /// @notice Shares an owner has asked to withdraw. They are out of totalShares, so they earn no rent,
    /// but they still own their slice of the reserves until removeLiquidity pays it after unlockAt
    mapping(address => uint256) public pendingShares;

    /// @notice When an owner's pending shares become withdrawable; a second request restarts it
    mapping(address => uint256) public unlockAt;

    /// @notice Pending shares in total. Share pricing and payouts divide by totalShares + totalPending,
    /// since pending shares still own reserves
    uint256 public totalPending;

    /// @dev Each owner's escrowed legs, in token units, in key order. The pool holds them as ERC-6909 claims
    /// above the reserves, so no swap, share price or other owner's payout reads them.
    mapping(address => uint256) internal escrow0Of;
    mapping(address => uint256) internal escrow1Of;

    /// @dev The escrow ledger's totals per leg. A sweep leaves this much of the pool's claims in place.
    uint128 internal escrowTotal0;
    uint128 internal escrowTotal1;
}
