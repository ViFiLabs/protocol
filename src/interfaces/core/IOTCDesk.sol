// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice Interface for the OTC desk on the core
/// @dev The desk's fills are bounded by their standing effect on nav(). A currency's effect is the net USDC its
/// desk fills booked to the hub, less what the net fiat they sold added to the exit value of the circulating fiat;
/// fees are left out. It is signed and stays until fills in the other direction unwind it. A fill is clipped so
/// that each live currency's effect, and the sum over the live currencies, stay within 5 bps either side of nav()
/// as it stood before the fill. The part of a request the clip leaves unfilled runs through VARQ in the same call,
/// at its ordinary price, and the call never reverts because of the bound. A fill that moves an effect back
/// toward zero is not clipped. When the effect of a live currency cannot be computed the desk fills nothing and
/// VARQ serves the whole request. The bound is in bps of nav(), which counts the dollars owed to queued vault
/// redemptions; against the vault's share price the same bound is nav() over the share-priced assets times as
/// many bps
interface IOTCDesk {
    /// @notice DEPRECATED: the desk no longer prices off a premium over the oracle rate - use OtcPricesSet instead.
    /// @param ccy The currency
    /// @param premiumLimit The premium over the oracle rate, in fiat per USD, WAD
    event OtcPremiumLimitSet(bytes32 indexed ccy, uint256 premiumLimit);

    /// @notice Emitted when the Allocator sets a currency's two OTC door prices
    /// @param ccy The currency
    /// @param pFwd The forward door's price, in fiat per USD, WAD; zero turns the door off
    /// @param pRev The reverse door's price, in fiat per USD, WAD; zero turns the door off
    event OtcPricesSet(bytes32 indexed ccy, uint256 pFwd, uint256 pRev);

    /// @notice Emitted when the Curator sets a currency's parked-book floors
    /// @param ccy The currency
    /// @param floorZF The share of the parked FT book at genesis that a forward fill may not sell below, WAD
    /// @param floorZR The share of the parked redemption book at genesis, WAD; recorded but does not bind
    event OtcFloorsSet(bytes32 indexed ccy, uint256 floorZF, uint256 floorZR);

    /// @notice Emitted when an expansion or contraction is filled, wholly or in part, by the OTC desk
    /// @dev Any unfilled remainder runs through the VARQ leg and is emitted as Expansion or Contraction. A fill
    /// smaller than the amount requested was limited by the parked books, the hub, or the bound on the desk's
    /// effect on nav()
    /// @param ccy The currency
    /// @param forward True for a forward fill (USDC in, FT out), false for a reverse fill
    /// @param caller The caller of the expansion or contraction
    /// @param fmr The rate the fill executed at, in fiat per USD, WAD
    /// @param amountIn The amount requested, in USDC 6 dp forward and FT WAD reverse
    /// @param filled The part of amountIn the desk filled, in the same units
    /// @param moved The amount paid out, in FT WAD forward and USDC 6 dp reverse
    /// @param fee The fee charged, in USDC 6 dp
    event OtcFilled(
        bytes32 indexed ccy,
        bool indexed forward,
        address indexed caller,
        uint256 fmr,
        uint256 amountIn,
        uint256 filled,
        uint256 moved,
        uint256 fee
    );

    /// @notice Sets the two door prices of the OTC desk for ccy
    /// @dev Allocator only. Prices are absolute, fiat per USD, WAD. A door opens while the street price the core
    /// recorded at the block's first touch is at or above its price, so a lower price keeps a door open for
    /// longer. A fill never clears at a posted price: a forward fill clears at the lowest of the block street
    /// price, the live street price and the live mint price, and a reverse fill at the highest of the block and
    /// live street prices. Zero turns a door off. Reverts on a non-zero price below half the live street price,
    /// and on any non-zero price while the currency's fee is zero. That bound reads the live street price, which a
    /// swap in the same block can move. Setting prices never changes the reverse high-water mark. The desk does not fill while the oracle rate is stale or while an
    /// accepted oracle print is pending; a print stays pending until a poke of the oracle gate commits it, also
    /// after its activation delay has passed
    /// @param ccy The currency
    /// @param pFwd The forward door's price, in fiat per USD, WAD; zero is off
    /// @param pRev The reverse door's price, in fiat per USD, WAD; zero is off
    function setOtcPrices(bytes32 ccy, uint256 pFwd, uint256 pRev) external;

    /// @notice Sets the floors below which OTC fills for ccy may not drain the parked books
    /// @dev Curator only. Only floorZF binds today
    /// @param ccy The currency
    /// @param floorZF The share of the parked FT book at genesis, WAD
    /// @param floorZR The share of the parked redemption book at genesis, WAD
    function setOtcFloors(bytes32 ccy, uint256 floorZF, uint256 floorZR) external;

    /// @notice Returns the OTC desk's state for ccy
    /// @param ccy The currency
    /// @return The two door prices and the two floors
    function otc(bytes32 ccy) external view returns (DataTypes.OtcState memory);

    /// @notice Returns the desk's observer word for ccy: the street price recorded at the first core touch of a
    /// block and the reverse high-water mark
    /// @dev The word is written by the first expansion or contraction of a block, so a read before that touch
    /// shows the previous block's price. Both prices are fiat per USD, WAD
    /// @param ccy The currency
    /// @return The street price at the first touch of block blockLow, the high-water mark, the low 32 bits of
    /// that block number, and the timestamp the mark was last raised
    function otcSnapshot(bytes32 ccy) external view returns (DataTypes.OtcSnapshot memory);
}
