// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice Read lens over MetaVifi: named getters over the core's public functions
/// @dev Holds no state but the core address and reads only the core's ABI, never its storage, so a new lens can
/// replace it without a core change. Every value is a live read that swaps, marks and fee growth move inside a
/// block. A trade's bound comes from a quote read before the trade, never from a value here. Never use a value
/// here as a settlement price or a hard floor
interface IViFiLens {
    /// @notice Returns the float a consumer other than the vault may take now
    /// @dev The float less any loss not yet marked and less the vault's reservations; zero when the float cannot
    /// cover the reservations. A donation can move it without moving the float ledger
    /// @return assets The amount, in USDC 6 dp
    function unreservedFloat() external view returns (uint256 assets);

    /// @notice Returns the USDC the core holds itself, outside the yield venues
    /// @dev A payout up to this amount takes nothing from a venue, so a venue's rounding cannot make it revert; size
    /// a claimFiat or a collectManagerFee by it when either refuses with Core__FrictionExceedsFloat. A balance, not a
    /// ledger: a donation raises it, and any payout or deployment earlier in the block lowers it
    /// @return assets The amount, in USDC 6 dp
    function idleUSDC() external view returns (uint256 assets);

    /// @notice DEPRECATED: use floatBufferFloor instead.
    /// @return assets The minimum deployment buffer, in USDC 6 dp
    function bufferFloor() external view returns (uint256 assets);

    /// @notice Returns the buffer floor: the idle USDC a venue deposit must leave, and the unreserved float a hub
    /// push must leave
    /// @dev One percent of the vault's NAV, which reads each currency's vpAMM price, so a swap moves it. A
    /// deployment limit, not a settlement price or a redemption limit
    /// @return assets The amount, in USDC 6 dp
    function floatBufferFloor() external view returns (uint256 assets);

    /// @notice Returns the core this lens reads
    /// @return metaVifi_ The core
    function metaVifi() external view returns (MetaVifi metaVifi_);

    /// @notice Returns the lens version
    /// @return version_ A semver string, such as "1.0.0"
    function version() external pure returns (string memory version_);

    /// @notice Returns the float: the vault's dollars not committed to any currency
    /// @dev A booked figure, not a balance, so a donation does not move it. It includes the dollars reserved for
    /// vault redemptions, and an unmarked loss can leave less to draw; unreservedFloat is what a consumer may take
    /// @return aU The float, in USDC 6 dp
    function float() external view returns (uint256 aU);

    /// @notice Returns id's six raw books in one call
    /// @param id The currency id
    /// @return sU The escrowed dollars, in USDC 6 dp
    /// @return hU The hub dollars, allocated to id but not yet deployed, in USDC 6 dp
    /// @return qU The vault's share of fees, in USDC 6 dp
    /// @return bU The rent owed to Guarantors, in USDC 6 dp
    /// @return zF The parked fiat tokens, WAD
    /// @return zR The parked redemption tokens, WAD
    function books(bytes32 id)
        external
        view
        returns (uint256 sU, uint256 hU, uint256 qU, uint256 bU, uint256 zF, uint256 zR);

    /// @notice Returns id's escrowed dollars plus its fee and hub books
    /// @dev The sum of the four dollar books that books returns
    /// @param id The currency id
    /// @return escrow The escrowed dollars plus the fee and hub books, in USDC 6 dp
    function eU(bytes32 id) external view returns (uint256 escrow);

    /// @notice Returns id's convergence purse: its escrowed dollars above its redemption-token supply
    /// @dev The purse pays for issuance above par and refills from issuance below it. Zero for a terminated
    /// currency, whose escrow books returns. Reverts with Core__HeadroomNegative if the escrow falls below the
    /// redemption-token supply
    /// @param id The currency id
    /// @return purse The purse, in USDC 6 dp
    function cU(bytes32 id) external view returns (uint256 purse);

    /// @notice Returns the reference rate id's rate source publishes, in fiat per USD, WAD
    /// @dev Oracle-derived, and the rate every mint prices at. It stays at the last accepted rate while
    /// stale. Never use this view as a settlement price, and never derive a trade's slippage bound from it
    /// @param id The currency id
    /// @return rate The rate, WAD
    function oR(bytes32 id) external view returns (uint256 rate);
    /// @notice Returns id's fiat-token supply over its redemption-token supply
    /// @dev Moves with every mint and burn. Reverts with Core__CurrencyTerminated for a terminated currency
    /// @param id The currency id
    /// @return rate The ratio, WAD
    function pR(bytes32 id) external view returns (uint256 rate);

    /// @notice Returns id's vpAMM spot price, in fiat tokens per redemption token
    /// @dev Read from the pool's current price, which a swap moves inside a block. Never a settlement price
    /// @param id The currency id
    /// @return rate The price, WAD
    function rho(bytes32 id) external view returns (uint256 rate);

    /// @notice Returns the denominator id's marks value its tokens by: the sum of pR and rho
    /// @dev Reads the vpAMM price, which a swap moves. For a terminated currency, returns the value fixed at
    /// termination, which claimFiat pays against
    /// @param id The currency id
    /// @return d The denominator, WAD
    function dMark(bytes32 id) external view returns (uint256 d);

    /// @notice Returns id's reserve ratio: its escrowed dollars over its redemption-token supply
    /// @dev type(uint256).max when no redemption tokens circulate. Does not revert for a terminated currency
    /// @param id The currency id
    /// @return ratio The ratio, WAD
    function rr(bytes32 id) external view returns (uint256 ratio);

    /// @notice Returns the dollars a single uncapped removal can raise from id now
    /// @dev Zero for a terminated currency. Reads the vpAMM reserves, which a swap moves. Forced loss
    /// realization can remove this amount, multiplied by 1e12 rather than recomputed in WAD, at the same
    /// state. removeDepth is also bounded by the NAV cap and the cooldown, so it may take less
    /// @param id The currency id
    /// @return capacity The amount, in USDC 6 dp, rounded down
    function liquidCapacity(bytes32 id) external view returns (uint256 capacity);

    /// @notice Returns liquidCapacity summed over every live currency
    /// @dev Equals the sum of the per-currency values exactly. Loops over the whole registry, and each
    /// currency's reserve read is its own call to the vpAMM hook, so the cost grows with the registry
    /// @return total The amount, in USDC 6 dp
    function liquidCapacityTotal() external view returns (uint256 total);

    /// @notice Returns the amount realizeForLoss would pull out of id at the current state
    /// @dev The loss past the vault claim split over the registry's liquid capacity, id's part of it, in
    /// USDC 6 dp. Reads the vpAMM reserves, which a swap moves; not a settlement or termination quote.
    /// Loops over the whole registry, so the cost grows with it. When the registry cannot cover the loss
    /// every share reads above its own capacity, and the driver stops at the loss
    /// @dev Reverts with Core__ForcedRealizationNotRequired while the vault claim still covers the loss,
    /// with Core__NoLiquidCapacity when no live currency has depth left, and with Core__UnknownCurrency
    /// for an unregistered id
    /// @param id The currency id
    /// @return share The amount, in USDC 6 dp
    function realizationShare(bytes32 id) external view returns (uint256 share);

    /// @notice Returns the band of lock rates terminateAt accepts for id now, with the spot lock the other doors use
    /// @dev Reads the vpAMM reserves and the books, which a swap, a mark or a depth change moves. When neither
    /// flag is set, terminateAt accepts a rate anywhere in the band; when either is set, it reverts at every rate.
    /// Not a settlement price, and the spot reads the vpAMM price, which a swap moves. Reverts with
    /// Core__CurrencyTerminated for a terminated currency and with Core__UnknownCurrency for an unregistered id
    /// @param id The currency id
    /// @return minLockedD The lowest rate terminateAt accepts, the protocol rate, WAD
    /// @return spot The rate the other doors would lock now, the protocol rate plus the vpAMM price, WAD
    /// @return maxLockedD The highest rate terminateAt accepts, WAD
    /// @return lossPending Whether a loss past the vault's claim stands
    /// @return venueSilent Whether a venue that holds value does not answer, or answers stale
    function terminationBand(bytes32 id)
        external
        view
        returns (uint256 minLockedD, uint256 spot, uint256 maxLockedD, bool lossPending, bool venueSilent);

    /// @notice Returns the funding rate a mint of id would apply now: redemption tokens issued per dollar
    /// @dev Below 1e18 a mint issues fewer redemption tokens per dollar and refills the purse; above it, more,
    /// paid from the purse. Staleness leaves the rate against the last accepted reference rate unchanged.
    /// Returns 1e18 when the rate would be above 1e18 with the purse effectively empty.
    /// Each mint moves this pre-trade quote. A mint that reaches the oracle crossing or
    /// exhausts headroom issues its remainder at par. Reverts with Core__CurrencyTerminated for a terminated
    /// currency and Core__ReferenceRateZero when the rate source has no rate
    /// @param id The currency id
    /// @return rate The funding rate, WAD
    function lambda(bytes32 id) external view returns (uint256 rate);

    /// @notice Returns id's OTC desk as the next fill in this block would see it
    /// @dev Prices are fiat per USD, WAD. The block street price is the live one unless the core has already
    /// recorded this block's price. Both street and mint prices read the vpAMM price, which a swap moves inside a
    /// block, so a door state here can change before a fill lands. Never a settlement price. Reverts with
    /// Core__CurrencyTerminated for a terminated currency
    /// @param id The currency id
    /// @return desk The two posted door prices, the block and live street prices, the live mint price, the reverse
    /// high-water mark after decay, each door's first failing check, and the timestamp the reverse door passes its
    /// mark check at the current street price
    function otcDesk(bytes32 id) external view returns (DataTypes.OtcDeskView memory desk);

    /// @notice Returns whether the Guardian's protocol-wide pause is in force
    /// @return paused True while block.timestamp is below pausedUntil
    function isPausedGlobal() external view returns (bool paused);

    /// @notice Returns whether id is paused, by the protocol-wide pause or its own
    /// @param id The currency id
    /// @return paused True while either pause is in force
    function isPaused(bytes32 id) external view returns (bool paused);
}
