// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice Interface for the OTC desk on the core
interface IOTCDesk {
    /// @notice Emitted when the Allocator sets a currency's OTC premium limit
    /// @param ccy The currency
    /// @param premiumLimit The premium over the oracle rate, in fiat per USD, WAD
    event OtcPremiumLimitSet(bytes32 indexed ccy, uint256 premiumLimit);

    /// @notice Emitted when the Curator sets a currency's parked-book floors
    /// @param ccy The currency
    /// @param floorZF The share of the parked FT book at genesis that a forward fill may not sell below, WAD
    /// @param floorZR The share of the parked redemption book at genesis, WAD; recorded but does not bind
    event OtcFloorsSet(bytes32 indexed ccy, uint256 floorZF, uint256 floorZR);

    /// @notice Emitted when an expansion or contraction is filled, wholly or in part, by the OTC desk
    /// @dev Any unfilled remainder runs through the VARQ leg and is emitted as Expansion or Contraction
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

    /// @notice Sets the premium over the oracle rate that OTC fills for ccy execute at
    /// @dev Allocator only. A zero limit is rejected. The desk does not fill while the oracle rate is stale
    /// or while an accepted oracle print is pending; a print stays pending until a poke of the oracle gate
    /// commits it, also after its activation delay has passed
    /// @param ccy The currency
    /// @param premiumLimit The premium, in fiat per USD, WAD
    function setOtcPremiumLimit(bytes32 ccy, uint256 premiumLimit) external;

    /// @notice Sets the floors below which OTC fills for ccy may not drain the parked books
    /// @dev Curator only. Only floorZF binds today
    /// @param ccy The currency
    /// @param floorZF The share of the parked FT book at genesis, WAD
    /// @param floorZR The share of the parked redemption book at genesis, WAD
    function setOtcFloors(bytes32 ccy, uint256 floorZF, uint256 floorZR) external;

    /// @notice Returns the OTC desk's state for ccy
    /// @param ccy The currency
    /// @return The premium limit and the two floors
    function otc(bytes32 ccy) external view returns (DataTypes.OtcState memory);
}
