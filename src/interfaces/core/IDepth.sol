// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// Shared by the core's NAV bound and deployment's minimum fee check.
uint256 constant DEPTH_NAV_CAP_BPS = 10;
// Maximum per-call decrease in one currency's full-exit redemption-token quote.
uint256 constant DEPTH_EXIT_CAP_BPS = 25;
// The vault's entry plus exit fee floor as a multiple of the NAV cap, so trading around depth calls loses money.
uint256 constant DEPTH_FEE_FLOOR_MULTIPLE = 5;
// The vault's entry fee and its exit fee each carry an equal share of that floor.
uint256 constant DEPTH_FEE_FLOOR_LEGS = 2;

/// @notice Interface for the core's liquidity in each currency's vpAMM: adding it, removing it, and measuring it
interface IDepth {
    /// @notice The maximum NAV movement allowed for one addDepth or removeDepth call
    /// @return cap The cap, in basis points of pre-call NAV
    function depthNavCapBps() external pure returns (uint256 cap);

    /// @notice Returns the earliest time either depth direction can run again
    /// @dev One cooldown is shared by addDepth and removeDepth across every currency
    /// @return at The time, in Unix seconds
    function depthNextAt() external view returns (uint256 at);

    /// @notice Mints id's tokens with hub dollars and adds the largest balanced slice to its vpAMM position
    /// @dev Keeper only; the Allocator reaches it through VifiKeeper. Like expansion, the mint uses the
    /// pre-trade funding rate up to the oracle crossing or headroom limit and issues any remainder at par.
    /// What the pool does not take stays in the parked books. A call cannot move vault NAV by
    /// more than 10 bps, and both depth directions share a seven-day cooldown. An eligible,
    /// unpriced redemption batch also holds both directions until fulfillEpoch strikes it. A global pause
    /// refuses fulfillEpoch, so the hold then lasts until the pause ends and the epoch is struck. Reverts
    /// above the hub balance,
    /// or while id is terminated. While the currency's OTC forward price is posted, also reverts when the call
    /// raises the parked fiat above its floor to more than a quarter of the currency's provision in value.
    /// The Guardian pause does not stop it
    /// @param id The currency
    /// @param usdcFromHub The hub dollars to spend, in USDC 6 dp
    /// @return rPooled The redemption tokens added to the pool, WAD
    /// @return fPooled The fiat tokens added to the pool, WAD
    function addDepth(bytes32 id, uint256 usdcFromHub) external returns (uint256 rPooled, uint256 fPooled);

    /// @notice Exercises rOut of id's redemption tokens for hub dollars
    /// @dev Keeper only. Spends the parked books first and pulls from the vpAMM only for the rest, without
    /// moving the currency's price. Its NAV movement is capped at 10 bps of pre-call vault NAV,
    /// and the currency's full-exit redemption-token quote may fall by at most 25 bps;
    /// both depth directions share a seven-day cooldown and wait for an eligible, unpriced epoch. A global
    /// pause refuses fulfillEpoch, so the wait then lasts until the pause ends and the epoch is struck.
    /// While the currency's OTC reverse price is posted, a call that adds dollars to the hub also reverts when
    /// the hub would exceed a quarter of the currency's provision; post the forward price alone first.
    /// Forced loss realization uses a separate path and is exempt from this limit.
    /// Reverts if the pull would take the pool below
    /// residualDepth, if the parked fiat cannot cover the exercise, or while id is terminated. The Guardian
    /// pause does not stop it.
    /// The pool can deliver one wei less than asked, so act on the returned amounts, not on rOut
    /// @param id The currency
    /// @param rOut The redemption tokens to exercise, WAD
    /// @return rExercised The redemption tokens exercised, WAD
    /// @return usdcToHub The dollars added to the hub, in USDC 6 dp, rounded down
    function removeDepth(bytes32 id, uint256 rOut) external returns (uint256 rExercised, uint256 usdcToHub);

    /// @notice Returns how many redemption tokens removeDepth may still take out of id's vpAMM
    /// @dev What must stay is the depth every holder would need if they all redeemed at once
    /// @param id The currency
    /// @return The amount, WAD
    function residualDepth(bytes32 id) external view returns (uint256);

    /// @notice Returns the dollars a single uncapped removal can raise from id now
    /// @dev Zero for a terminated currency. Reads the vpAMM position, which a swap moves. Forced loss
    /// realization can remove this amount, multiplied by 1e12 rather than recomputed in WAD, at the same
    /// state. removeDepth is also bounded by the NAV cap and the cooldown, so it may take less
    /// @param id The currency
    /// @return The amount, in USDC 6 dp, rounded down
    function liquidCapacity(bytes32 id) external view returns (uint256);

    /// @notice Returns liquidCapacity summed over every live currency
    /// @dev Equals the sum of the per-currency values exactly. Loops over the whole registry
    /// @return total The amount, in USDC 6 dp
    function liquidCapacityTotal() external view returns (uint256 total);

    /// @notice Returns the value of the core's vpAMM position in id
    /// @dev Reads the position from the PoolManager rather than token balances, so a transfer to the core
    /// cannot inflate it. Values it at the live pool price, which a swap moves
    /// @param id The currency
    /// @return The value, in USDC 6 dp
    function navLP(bytes32 id) external view returns (uint256);
}
