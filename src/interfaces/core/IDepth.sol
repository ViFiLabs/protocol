// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for the core's liquidity in each currency's vpAMM: adding it, removing it, and measuring it
interface IDepth {
    /// @notice Moves dollars from a currency's hub into its vpAMM
    /// @dev VifiKeeper only. The dollars mint a fresh FT and RT pair into the parked books, and the largest
    /// balanced slice of that mint enters the pool at the live rate. Moves no dollar out of the core. Reverts
    /// for a terminated or paused currency
    /// @param id The currency
    /// @param usdcFromHub The hub dollars to deploy, in USDC 6 dp
    /// @return rPooled The RT that entered the pool, WAD
    /// @return fPooled The FT that entered the pool, WAD
    function addDepth(bytes32 id, uint256 usdcFromHub) external returns (uint256 rPooled, uint256 fPooled);

    /// @notice Turns RT back into hub dollars
    /// @dev VifiKeeper only. Exercises the parked RT first, against parked fiat, and pulls from the pool only
    /// for the shortfall. Never burns RT without paying out its fiat leg, and reverts when the parked fiat
    /// cannot cover the exercise. Reverts for a terminated or paused currency
    /// @param id The currency
    /// @param rOut The RT to convert, WAD
    /// @return rExercised The RT exercised, WAD
    /// @return usdcToHub The dollars returned to the hub, in USDC 6 dp
    function removeDepth(bytes32 id, uint256 rOut) external returns (uint256 rExercised, uint256 usdcToHub);

    /// @notice Returns how much RT a single removeDepth can take out of the pool
    /// @dev The same bound removeDepth enforces, so the refusal point and this number cannot disagree
    /// @param id The currency
    /// @return The RT, WAD
    function residualDepth(bytes32 id) external view returns (uint256);

    /// @notice Returns the dollars a single removeDepth can raise from a currency
    /// @dev Counts the parked books first and the pool second, in the order removeDepth takes them. Zero for a
    /// terminated currency
    /// @param id The currency
    /// @return The dollars, in USDC 6 dp
    function liquidCapacity(bytes32 id) external view returns (uint256);

    /// @notice Returns liquidCapacity summed over every live currency
    /// @dev Sums the per-currency figures, so it equals their sum exactly. Loops over the whole registry
    /// @return total The dollars, in USDC 6 dp
    function liquidCapacityTotal() external view returns (uint256 total);

    /// @notice Returns the booked value of the core's vpAMM position in a currency
    /// @dev Read from the position's liquidity and the live price, never from a token balance, so a transfer
    /// into the core cannot raise it. Excludes the parked books
    /// @param id The currency
    /// @return The value, in USDC 6 dp
    function navLP(bytes32 id) external view returns (uint256);
}
